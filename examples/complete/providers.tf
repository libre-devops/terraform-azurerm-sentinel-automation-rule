provider "azurerm" {
  features {}

  # azurerm 5 registers no resource providers by default, so name the ones this example needs: the
  # Log Analytics workspace, its Sentinel onboarding and the automation rules, the playbook, its
  # API connection, and the role assignment (registration is per subscription, so this covers the
  # azapi connection too).
  resource_providers_to_register = [
    "Microsoft.Authorization",
    "Microsoft.Logic",
    "Microsoft.OperationalInsights",
    "Microsoft.SecurityInsights",
    "Microsoft.Web",
  ]

  storage_use_azuread = true
  use_oidc            = true
}
