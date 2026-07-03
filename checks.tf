# check blocks run after every plan and apply and warn (without blocking) on configuration that would
# quietly misbehave.

# An expiration in the past means the rule is created already disabled, which is almost always a
# stale date left behind from a copy-paste. timestamp() resolves at apply, so this warns on every
# run the rule stays expired.
check "expirations_in_future" {
  assert {
    condition = alltrue([
      for r in values(var.automation_rules) :
      r.expiration == null ? true : try(timecmp(r.expiration, timestamp()) > 0, true)
    ])
    error_message = "One or more automation rules have an expiration in the past, so Sentinel treats them as disabled."
  }
}

# Alert-triggered rules only support playbook actions (incident modifications need an incident).
check "alert_rules_only_run_playbooks" {
  assert {
    condition = alltrue([
      for r in values(var.automation_rules) :
      r.triggers_on == "Alerts" ? (length(r.action_incident) == 0 && length(r.action_incident_task) == 0) : true
    ])
    error_message = "One or more rules trigger on Alerts but carry incident actions; alert-triggered rules can only run playbooks."
  }
}
