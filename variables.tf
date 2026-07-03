variable "automation_rules" {
  description = <<DESC
Automation rules keyed by a label that doubles as the display name unless display_name is set.
Azure requires the rule's resource name to be a UUID: the module derives a deterministic one from
the label (uuidv5), so re-running Terraform never churns the rule; set `name` to adopt an existing
UUID instead.

Triggering: `triggers_on` defaults to Incidents and `triggers_when` to Created. Conditions are
typed property conditions (`conditions`, jsonencoded by the module) or a raw `condition_json`
passthrough for the advanced shapes (changed-property conditions and boolean containers), one or
the other per rule.

Actions: `action_incident` (modify status, severity, owner, labels; classification is required
when closing), `action_incident_task` (add a task), and `action_playbook` (run a Logic App
playbook by id). Every rule needs at least one action.
DESC

  type = map(object({
    order = number

    name         = optional(string)
    display_name = optional(string)
    enabled      = optional(bool, true)
    expiration   = optional(string)

    triggers_on   = optional(string, "Incidents")
    triggers_when = optional(string, "Created")

    conditions = optional(list(object({
      property = string
      operator = string
      values   = list(string)
    })))
    condition_json = optional(string)

    action_incident = optional(list(object({
      order = number

      status                 = optional(string)
      classification         = optional(string)
      classification_comment = optional(string)
      labels                 = optional(list(string))
      owner_id               = optional(string)
      severity               = optional(string)
    })), [])

    action_incident_task = optional(list(object({
      order = number

      title       = string
      description = optional(string)
    })), [])

    action_playbook = optional(list(object({
      order = number

      logic_app_id = string
      tenant_id    = optional(string)
    })), [])
  }))
  default = {}

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : r.order >= 1 && r.order <= 1000])
    error_message = "order must be between 1 and 1000."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : r.name == null ? true : can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", r.name))])
    error_message = "name, when set, must be a UUID (Azure requires automation rule names to be UUIDs); leave it unset to get a deterministic UUID derived from the label."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : contains(["Incidents", "Alerts"], r.triggers_on)])
    error_message = "triggers_on must be Incidents or Alerts."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : contains(["Created", "Updated"], r.triggers_when)])
    error_message = "triggers_when must be Created or Updated."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : !(r.conditions != null && r.condition_json != null)])
    error_message = "A rule takes typed conditions or a raw condition_json, not both."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : r.condition_json == null ? true : can(jsondecode(r.condition_json))])
    error_message = "condition_json must be a valid JSON string (a JSON array of condition objects)."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for c in coalesce(r.conditions, []) : contains([
          "Equals", "NotEquals", "Contains", "NotContains",
          "StartsWith", "NotStartsWith", "EndsWith", "NotEndsWith"
        ], c.operator)
      ])
    ])
    error_message = "A condition operator must be one of Equals, NotEquals, Contains, NotContains, StartsWith, NotStartsWith, EndsWith, NotEndsWith."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : (length(r.action_incident) + length(r.action_incident_task) + length(r.action_playbook)) > 0])
    error_message = "Every automation rule needs at least one action (action_incident, action_incident_task, or action_playbook)."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident :
        a.status != null || a.labels != null || a.owner_id != null || a.severity != null
      ])
    ])
    error_message = "Every action_incident must set at least one of status, labels, owner_id, severity."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident : a.status == null ? true : contains(["New", "Active", "Closed"], a.status)
      ])
    ])
    error_message = "action_incident status must be New, Active, or Closed."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident : a.severity == null ? true : contains(["Informational", "Low", "Medium", "High"], a.severity)
      ])
    ])
    error_message = "action_incident severity must be Informational, Low, Medium, or High."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident : a.classification == null ? true : contains([
          "Undetermined", "BenignPositive_SuspiciousButExpected", "FalsePositive_InaccurateData",
          "FalsePositive_IncorrectAlertLogic", "TruePositive_SuspiciousActivity"
        ], a.classification)
      ])
    ])
    error_message = "action_incident classification must be one of Undetermined, BenignPositive_SuspiciousButExpected, FalsePositive_InaccurateData, FalsePositive_IncorrectAlertLogic, TruePositive_SuspiciousActivity."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident : a.status == "Closed" ? a.classification != null : true
      ])
    ])
    error_message = "An action_incident that closes the incident (status = Closed) must set a classification."
  }

  validation {
    condition = alltrue([
      for r in values(var.automation_rules) : alltrue([
        for a in r.action_incident : a.classification_comment == null ? true : a.status == "Closed"
      ])
    ])
    error_message = "classification_comment is only allowed when status is Closed."
  }

  validation {
    condition     = alltrue([for r in values(var.automation_rules) : r.expiration == null ? true : can(formatdate("YYYY", r.expiration))])
    error_message = "expiration must be an RFC3339 UTC timestamp (for example 2027-01-01T00:00:00Z)."
  }
}

variable "workspace_id" {
  description = <<DESC
The workspace the automation rules apply to. Accepts either the Log Analytics workspace id or,
better, the sentinel module's onboarding_id (an onboardingStates id): the workspace id is parsed
back out of it, and taking the onboarding id makes the Sentinel onboarding dependency explicit.
DESC

  type     = string
  nullable = false

  validation {
    condition     = can(regex("(?i)/providers/Microsoft.OperationalInsights/workspaces/[^/]+$", var.workspace_id)) || can(regex("(?i)/providers/Microsoft.OperationalInsights/workspaces/[^/]+/providers/Microsoft.SecurityInsights/onboardingStates/", var.workspace_id))
    error_message = "workspace_id must be a Log Analytics workspace id or a Sentinel onboarding (onboardingStates) id."
  }
}
