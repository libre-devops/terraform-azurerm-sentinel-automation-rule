output "automation_rule_ids" {
  description = "Map of rule label to id."
  value       = module.sentinel_automation_rule.automation_rule_ids
}

output "automation_rule_names" {
  description = "Map of rule label to the deterministic UUID name."
  value       = module.sentinel_automation_rule.automation_rule_names
}
