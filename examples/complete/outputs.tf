output "automation_rule_ids" {
  description = "Map of rule label to id."
  value       = module.sentinel_automation_rule.automation_rule_ids
}

output "automation_rule_ids_zipmap" {
  description = "Map of rule label to { name, id }."
  value       = module.sentinel_automation_rule.automation_rule_ids_zipmap
}

output "automation_rule_names" {
  description = "Map of rule label to the rule's UUID name."
  value       = module.sentinel_automation_rule.automation_rule_names
}

output "playbook_id" {
  description = "The Logic App the notify-on-incident rule runs."
  value       = azurerm_logic_app_workflow.playbook.id
}
