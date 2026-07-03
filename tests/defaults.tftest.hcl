# Tests for the module. azurerm is mocked (no credentials, no cloud):
#   terraform init -backend=false && terraform test

mock_provider "azurerm" {}

variables {
  workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.OperationalInsights/workspaces/log-ldo-uks-tst-001"
}

# The full surface on one rule: typed conditions, every action type, and the defaults (deterministic
# UUID name, label as display name, Incidents/Created triggering).
run "full_rule" {
  command = apply

  variables {
    automation_rules = {
      "triage-high-severity" = {
        order = 10

        conditions = [
          { property = "IncidentSeverity", operator = "Equals", values = ["High", "Medium"] },
          { property = "IncidentTitle", operator = "Contains", values = ["brute force"] },
        ]

        action_incident = [
          { order = 1, severity = "High", labels = ["triage"] },
          { order = 2, status = "Active", owner_id = "00000000-0000-0000-0000-000000000042" },
        ]

        action_incident_task = [
          { order = 3, title = "Confirm affected accounts", description = "Check the sign-in logs." },
        ]

        action_playbook = [
          {
            order        = 4
            logic_app_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Logic/workflows/playbook-notify"
            tenant_id    = "00000000-0000-0000-0000-0000000000aa"
          },
        ]
      }
    }
  }

  assert {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", azurerm_sentinel_automation_rule.this["triage-high-severity"].name))
    error_message = "The rule name should be a deterministic UUID derived from the label."
  }

  assert {
    condition     = azurerm_sentinel_automation_rule.this["triage-high-severity"].display_name == "triage-high-severity"
    error_message = "display_name should default to the map key."
  }

  assert {
    condition     = azurerm_sentinel_automation_rule.this["triage-high-severity"].triggers_on == "Incidents" && azurerm_sentinel_automation_rule.this["triage-high-severity"].triggers_when == "Created"
    error_message = "Triggering should default to Incidents/Created."
  }

  assert {
    condition     = jsondecode(azurerm_sentinel_automation_rule.this["triage-high-severity"].condition_json)[0].conditionProperties.propertyName == "IncidentSeverity"
    error_message = "Typed conditions should serialize into the ARM property-condition shape."
  }

  assert {
    condition     = length(jsondecode(azurerm_sentinel_automation_rule.this["triage-high-severity"].condition_json)) == 2
    error_message = "Both typed conditions should serialize."
  }
}

# The same label always derives the same UUID (stability across runs), and an explicit name wins.
run "deterministic_and_explicit_names" {
  command = apply

  variables {
    automation_rules = {
      "close-known-noise" = {
        order = 20
        name  = "11111111-2222-4333-8444-555555555555"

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

      "triage-high-severity" = {
        order           = 10
        action_incident = [{ order = 1, severity = "High" }]
      }
    }
  }

  assert {
    condition     = azurerm_sentinel_automation_rule.this["close-known-noise"].name == "11111111-2222-4333-8444-555555555555"
    error_message = "An explicit name should win over the derived UUID."
  }

  assert {
    condition     = azurerm_sentinel_automation_rule.this["triage-high-severity"].name == uuidv5("url", "libre-devops/sentinel-automation-rule/triage-high-severity")
    error_message = "The derived name should be the documented uuidv5 of the label."
  }

  assert {
    condition     = jsondecode(azurerm_sentinel_automation_rule.this["close-known-noise"].condition_json)[0].conditionProperties.propertyValues[0] == "Azure Security Center"
    error_message = "condition_json should pass through untouched."
  }
}

# An onboarding (onboardingStates) id is accepted and parsed back to the workspace id.
run "parses_onboarding_id" {
  command = apply

  variables {
    workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.OperationalInsights/workspaces/log-ldo-uks-tst-001/providers/Microsoft.SecurityInsights/onboardingStates/default"

    automation_rules = {
      "tag-everything" = {
        order           = 5
        action_incident = [{ order = 1, labels = ["seen-by-terraform"] }]
      }
    }
  }

  assert {
    condition     = azurerm_sentinel_automation_rule.this["tag-everything"].log_analytics_workspace_id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.OperationalInsights/workspaces/log-ldo-uks-tst-001"
    error_message = "The workspace id should be parsed out of the onboarding id."
  }
}

# An alert-triggered rule carrying incident actions trips the check.
run "flags_alert_rule_with_incident_actions" {
  command = apply

  variables {
    automation_rules = {
      "bad-alert-rule" = {
        order       = 30
        triggers_on = "Alerts"

        action_incident = [{ order = 1, severity = "Low" }]
      }
    }
  }

  expect_failures = [check.alert_rules_only_run_playbooks]
}

# A past expiration trips the future-expiration check.
run "flags_past_expiration" {
  command = apply

  variables {
    automation_rules = {
      "expired-rule" = {
        order      = 40
        expiration = "2020-01-01T00:00:00Z"

        action_incident = [{ order = 1, labels = ["stale"] }]
      }
    }
  }

  expect_failures = [check.expirations_in_future]
}

# Closing without a classification is rejected.
run "rejects_close_without_classification" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order           = 1
        action_incident = [{ order = 1, status = "Closed" }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}

# A classification comment outside a close is rejected.
run "rejects_comment_without_close" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order           = 1
        action_incident = [{ order = 1, status = "Active", classification_comment = "why?" }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}

# A rule without any action is rejected.
run "rejects_rule_without_actions" {
  command = plan

  variables {
    automation_rules = {
      bad = { order = 1 }
    }
  }

  expect_failures = [var.automation_rules]
}

# An action_incident without any property to modify is rejected.
run "rejects_empty_incident_action" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order           = 1
        action_incident = [{ order = 1 }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}

# Typed conditions and condition_json on the same rule are rejected.
run "rejects_both_condition_forms" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order          = 1
        conditions     = [{ property = "IncidentSeverity", operator = "Equals", values = ["High"] }]
        condition_json = "[]"

        action_incident = [{ order = 1, severity = "High" }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}

# A bad condition operator is rejected.
run "rejects_bad_operator" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order      = 1
        conditions = [{ property = "IncidentSeverity", operator = "IsExactly", values = ["High"] }]

        action_incident = [{ order = 1, severity = "High" }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}

# An out-of-range order is rejected.
run "rejects_bad_order" {
  command = plan

  variables {
    automation_rules = {
      bad = {
        order           = 1001
        action_incident = [{ order = 1, severity = "High" }]
      }
    }
  }

  expect_failures = [var.automation_rules]
}
