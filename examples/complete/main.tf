# Every feature of the module: typed property conditions, a raw condition_json passthrough, incident
# modification (including a classified close), incident tasks, and a playbook action against a real
# Logic App, with the "Azure Security Insights" service principal granted the Microsoft Sentinel
# Automation Contributor role on the resource group, which is the grant playbook-running automation
# rules require. Applied then destroyed in one CI run.
locals {
  location   = lookup(var.regions, var.loc, "uksouth")
  rg_name    = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  law_name   = "log-${var.short}-${var.loc}-${terraform.workspace}-002"
  logic_name = "logic-${var.short}-${var.loc}-${terraform.workspace}-002"
}

data "azurerm_client_config" "current" {}

# The first-party Sentinel automation service principal (appId 98785600-1bb7-4fb9-b9fa-19afe2c8a360
# in every tenant); it is the identity Sentinel uses to trigger playbooks.
data "azuread_service_principal" "sentinel_automation" {
  client_id = "98785600-1bb7-4fb9-b9fa-19afe2c8a360"
}

module "tags" {
  source  = "libre-devops/tags/azurerm"
  version = "~> 4.0"

  cost_centre     = "1888/67"
  owner           = "platform@example.com"
  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo
  additional_tags = { Application = "terraform-azurerm-sentinel-automation-rule" }
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 4.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

module "log_analytics" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 4.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  log_analytics_workspaces = { (local.law_name) = {} }
}

module "sentinel" {
  source  = "libre-devops/sentinel/azurerm"
  version = "~> 4.0"

  workspace_id = module.log_analytics.workspace_ids[local.law_name]
}

# The playbook the RunPlaybook action triggers. A bare consumption workflow is enough to prove the
# wiring; real playbooks come from your Logic App deployment.
resource "azurerm_logic_app_workflow" "playbook" {
  resource_group_name = module.rg.names[local.rg_name]
  location            = local.location
  tags                = module.tags.tags
  name                = local.logic_name
}

# Sentinel triggers playbooks as the Azure Security Insights service principal, which needs the
# Microsoft Sentinel Automation Contributor role on the resource group holding the playbook.
module "sentinel_automation_grant" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 4.0"

  role_assignments = {
    sentinel-playbook-grant = {
      scope          = module.rg.ids[local.rg_name]
      principal_ids  = [data.azuread_service_principal.sentinel_automation.object_id]
      role_names     = ["Microsoft Sentinel Automation Contributor"]
      principal_type = "ServicePrincipal"
      description    = "Allows Sentinel automation rules to trigger playbooks in this resource group."
    }
  }
}

module "sentinel_automation_rule" {
  source = "../../"

  workspace_id = module.sentinel.onboarding_id

  automation_rules = {
    # Typed property conditions, incident escalation, an owner, and incident tasks.
    "triage-high-severity" = {
      order      = 10
      expiration = "2030-01-01T00:00:00Z"

      conditions = [
        { property = "IncidentSeverity", operator = "Equals", values = ["High", "Medium"] },
        { property = "IncidentTitle", operator = "Contains", values = ["brute force", "password spray"] },
      ]

      action_incident = [
        { order = 1, severity = "High", labels = ["triage", "identity"] },
        { order = 2, status = "Active", owner_id = data.azurerm_client_config.current.object_id },
      ]

      action_incident_task = [
        { order = 3, title = "Confirm affected accounts", description = "Check the sign-in logs for the listed UPNs." },
        { order = 4, title = "Reset exposed credentials" },
      ]
    }

    # A raw condition_json passthrough (the advanced escape hatch) and a classified close.
    "close-known-noise" = {
      order = 500

      condition_json = jsonencode([
        {
          conditionType = "Property"
          conditionProperties = {
            propertyName   = "IncidentProviderName"
            operator       = "Equals"
            propertyValues = ["Azure Security Center"]
          }
        }
      ])

      action_incident = [
        {
          order                  = 1
          status                 = "Closed"
          classification         = "BenignPositive_SuspiciousButExpected"
          classification_comment = "Known scanner traffic from the vulnerability platform."
        },
      ]
    }

    # A playbook action: runs the Logic App above on every new incident. Waits on the role grant,
    # because Sentinel validates its playbook permissions when the rule is created.
    "notify-on-incident" = {
      order = 200

      action_playbook = [
        {
          order        = 1
          logic_app_id = azurerm_logic_app_workflow.playbook.id
          tenant_id    = data.azurerm_client_config.current.tenant_id
        },
      ]
    }
  }

  depends_on = [module.sentinel_automation_grant]
}
