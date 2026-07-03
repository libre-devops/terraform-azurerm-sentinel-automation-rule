provider "azurerm" {
  features {}

  storage_use_azuread = true
  use_oidc            = true
}

# Used only to resolve the first-party Azure Security Insights service principal. Authenticates
# exactly like azurerm (OIDC in CI, az CLI locally).
provider "azuread" {
  use_oidc = true
}
