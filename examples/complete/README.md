<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Every feature of the module. Typed property conditions, a raw condition_json passthrough, incident
escalation with an owner, incident tasks, a classified close, and a playbook action against a real
functional playbook: a Logic App carrying the Microsoft Sentinel incident trigger (Sentinel
refuses playbooks without it) wired through the api-connection module with a managed identity,
plus the Microsoft Sentinel Automation Contributor grant to the first-party Azure Security
Insights service principal that playbook-running rules require. Run it with `just e2e complete`,
which applies the stack then always destroys it.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
  version = "~> 5.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

module "log_analytics" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  log_analytics_workspaces = { (local.law_name) = {} }
}

module "sentinel" {
  source  = "libre-devops/sentinel/azurerm"
  version = "~> 5.0"

  workspace_id = module.log_analytics.workspace_ids[local.law_name]
}

# The credential half of the playbook: a Microsoft Sentinel API connection authenticating with a
# managed identity, from the api-connection module.
module "api_connection" {
  source  = "libre-devops/api-connection/azapi"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  api_connections = {
    "azuresentinel-mi" = {
      managed_api_name     = "azuresentinel"
      use_managed_identity = true
    }
  }
}

# The playbook the RunPlaybook action triggers. Sentinel validates at rule creation that the
# workflow really carries the Microsoft Sentinel incident trigger, so this is a functional
# playbook: a system identity, the $connections parameter wired to the connection above, and the
# incident webhook trigger added below.
resource "azurerm_logic_app_workflow" "playbook" {
  resource_group_name = module.rg.names[local.rg_name]
  location            = local.location
  tags                = module.tags.tags
  name                = local.logic_name

  identity {
    type = "SystemAssigned"
  }

  workflow_parameters = {
    "$connections" = jsonencode({ defaultValue = {}, type = "Object" })
  }

  parameters = {
    "$connections" = jsonencode({
      azuresentinel = {
        connectionId   = module.api_connection.api_connection_ids["azuresentinel-mi"]
        connectionName = "azuresentinel-mi"
        id             = module.api_connection.api_connections["azuresentinel-mi"].managed_api_id
        connectionProperties = {
          authentication = { type = "ManagedServiceIdentity" }
        }
      }
    })
  }
}

# The Microsoft Sentinel incident trigger (the shape the portal's "Microsoft Sentinel incident"
# trigger generates); the automation rule below refuses playbooks without it.
resource "azurerm_logic_app_trigger_custom" "sentinel_incident" {
  logic_app_id = azurerm_logic_app_workflow.playbook.id
  name         = "Microsoft_Sentinel_incident"

  body = jsonencode({
    type = "ApiConnectionWebhook"
    inputs = {
      body = { callback_url = "@{listCallbackUrl()}" }
      host = {
        connection = { name = "@parameters('$connections')['azuresentinel']['connectionId']" }
      }
      path = "/incident-creation"
    }
  })
}

# Sentinel triggers playbooks as the Azure Security Insights service principal, which needs the
# Microsoft Sentinel Automation Contributor role on the resource group holding the playbook.
module "sentinel_automation_grant" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.0"

  role_assignments = {
    sentinel-playbook-grant = {
      scope          = module.rg.ids[local.rg_name]
      principal_ids  = [var.sentinel_automation_object_id]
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

      # The raw escape hatch carries any triggering-logic JSON the typed form does not model.
      # (Condition values are validated server-side per property: IncidentProviderName, for
      # example, only accepts the service's provider enum.)
      condition_json = jsonencode([
        {
          conditionType = "Property"
          conditionProperties = {
            propertyName   = "IncidentTitle"
            operator       = "Contains"
            propertyValues = ["scanner", "vulnerability platform"]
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

    # A playbook action: runs the Logic App above on every new incident. Waits on the role grant
    # and the incident trigger, because Sentinel validates both when the rule is created.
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

  depends_on = [module.sentinel_automation_grant, azurerm_logic_app_trigger_custom.sentinel_incident]
}
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.0.0, < 6.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_api_connection"></a> [api\_connection](#module\_api\_connection) | libre-devops/api-connection/azapi | ~> 5.0 |
| <a name="module_log_analytics"></a> [log\_analytics](#module\_log\_analytics) | libre-devops/log-analytics-workspace/azurerm | ~> 5.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_sentinel"></a> [sentinel](#module\_sentinel) | libre-devops/sentinel/azurerm | ~> 5.0 |
| <a name="module_sentinel_automation_grant"></a> [sentinel\_automation\_grant](#module\_sentinel\_automation\_grant) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_sentinel_automation_rule"></a> [sentinel\_automation\_rule](#module\_sentinel\_automation\_rule) | ../../ | n/a |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [azurerm_logic_app_trigger_custom.sentinel_incident](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/logic_app_trigger_custom) | resource |
| [azurerm_logic_app_workflow.playbook](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/logic_app_workflow) | resource |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short Azure region code used in resource names (for example uks). | `string` | `"uks"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to Azure region slugs. | `map(string)` | <pre>{<br/>  "eus": "eastus",<br/>  "euw": "westeurope",<br/>  "uks": "uksouth",<br/>  "ukw": "ukwest"<br/>}</pre> | no |
| <a name="input_sentinel_automation_object_id"></a> [sentinel\_automation\_object\_id](#input\_sentinel\_automation\_object\_id) | The object id of the first-party Azure Security Insights service principal in YOUR tenant (the identity Sentinel triggers playbooks as). Look it up with: az ad sp show --id 98785600-1bb7-4fb9-b9fa-19afe2c8a360 --query id -o tsv. Taken as an input because reading it via the azuread provider needs Graph directory permissions CI principals often lack. | `string` | `"623768a3-d045-4706-9e32-8baa0c8f6c14"` | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_automation_rule_ids"></a> [automation\_rule\_ids](#output\_automation\_rule\_ids) | Map of rule label to id. |
| <a name="output_automation_rule_ids_zipmap"></a> [automation\_rule\_ids\_zipmap](#output\_automation\_rule\_ids\_zipmap) | Map of rule label to { name, id }. |
| <a name="output_automation_rule_names"></a> [automation\_rule\_names](#output\_automation\_rule\_names) | Map of rule label to the rule's UUID name. |
| <a name="output_playbook_id"></a> [playbook\_id](#output\_playbook\_id) | The Logic App the notify-on-incident rule runs. |
<!-- END_TF_DOCS -->
