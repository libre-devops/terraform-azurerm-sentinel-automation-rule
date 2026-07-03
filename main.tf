locals {
  # The workspace id, parsed back out of an onboarding (onboardingStates) id when given one. Taking
  # the sentinel module's onboarding_id makes the onboarding dependency explicit in composition.
  workspace_id = can(regex("(?i)/providers/Microsoft.SecurityInsights/onboardingStates/", var.workspace_id)) ? regex("(?i)^(.*)/providers/Microsoft\\.SecurityInsights/onboardingStates/[^/]*$", var.workspace_id)[0] : var.workspace_id

  # Azure requires the rule name to be a UUID. Deriving it from the label keeps it deterministic
  # across runs and across workspaces; an explicit name wins for adopting existing rules.
  rule_names = {
    for label, r in var.automation_rules : label => coalesce(r.name, uuidv5("url", "libre-devops/sentinel-automation-rule/${label}"))
  }

  # Typed property conditions serialized into the ARM triggering-logic shape. Raw condition_json
  # passes through untouched for the advanced shapes (changed-property conditions, boolean
  # containers) the typed form does not model.
  condition_json = {
    for label, r in var.automation_rules : label => (
      r.condition_json != null ? r.condition_json : (
        r.conditions == null ? null : jsonencode([
          for c in r.conditions : {
            conditionType = "Property"
            conditionProperties = {
              propertyName   = c.property
              operator       = c.operator
              propertyValues = c.values
            }
          }
        ])
      )
    )
  }
}

resource "azurerm_sentinel_automation_rule" "this" {
  for_each = var.automation_rules

  log_analytics_workspace_id = local.workspace_id
  name                       = local.rule_names[each.key]
  display_name               = coalesce(each.value.display_name, each.key)
  order                      = each.value.order

  enabled        = each.value.enabled
  expiration     = each.value.expiration
  triggers_on    = each.value.triggers_on
  triggers_when  = each.value.triggers_when
  condition_json = local.condition_json[each.key]

  dynamic "action_incident" {
    for_each = each.value.action_incident

    content {
      order = action_incident.value.order

      status                 = action_incident.value.status
      classification         = action_incident.value.classification
      classification_comment = action_incident.value.classification_comment
      labels                 = action_incident.value.labels
      owner_id               = action_incident.value.owner_id
      severity               = action_incident.value.severity
    }
  }

  dynamic "action_incident_task" {
    for_each = each.value.action_incident_task

    content {
      order = action_incident_task.value.order

      title       = action_incident_task.value.title
      description = action_incident_task.value.description
    }
  }

  dynamic "action_playbook" {
    for_each = each.value.action_playbook

    content {
      order = action_playbook.value.order

      logic_app_id = action_playbook.value.logic_app_id
      tenant_id    = action_playbook.value.tenant_id
    }
  }
}
