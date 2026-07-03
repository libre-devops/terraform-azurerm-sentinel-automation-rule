output "automation_rule_ids" {
  description = "Map of rule label to its id."
  value       = { for k, r in azurerm_sentinel_automation_rule.this : k => r.id }
}

output "automation_rule_ids_zipmap" {
  description = "Map of rule label to { name, id }, for easy composition with other modules."
  value       = { for k, r in azurerm_sentinel_automation_rule.this : k => { name = r.name, id = r.id } }
}

output "automation_rule_names" {
  description = "Map of rule label to the rule's UUID name (deterministic unless overridden)."
  value       = { for k, r in azurerm_sentinel_automation_rule.this : k => r.name }
}

output "automation_rules" {
  description = "Map of rule label to the full automation rule object."
  value       = azurerm_sentinel_automation_rule.this
}

output "workspace_id" {
  description = "The Log Analytics workspace id the rules apply to (parsed from an onboarding id when one was given)."
  value       = local.workspace_id
}
