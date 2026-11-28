data "azurerm_client_config" "current" {}
data "azurerm_container_registry" "shared" {
  name                = var.registry_name
  resource_group_name = "rg-yotta-shared-eus"
}
data "azurerm_log_analytics_workspace" "shared" {
  name                = "log-yotta-bill-eus-01"
  resource_group_name = "rg-yotta-shared-eus"
}
data "azurerm_monitor_action_group" "ops" {
  name                = "ag-yotta-ops-eus"
  resource_group_name = "rg-yotta-shared-eus"
}

locals {
  prod   = var.environment == "prod"
  prefix = local.prod ? "10.42" : "10.43"
  env    = var.environment
  suffix = var.global_name_suffix
  tags   = { customer = "YOTTAHUB", project = "multicloud-billing", environment = local.env, managed_by = "terraform" }
}

resource "azurerm_resource_group" "workload" {
  name     = "rg-yotta-${local.env}-eus"
  location = "eastus"
  tags     = local.tags
  lifecycle {
    precondition {
      condition     = local.prod == (var.model != null)
      error_message = "Supply a verified model configuration only for production; development has no AI deployment."
    }
    precondition {
      condition     = !local.prod || var.postgres_zone != var.postgres_standby_zone
      error_message = "The production PostgreSQL primary and standby zones must differ."
    }
  }
}
resource "azurerm_user_assigned_identity" "app" {
  for_each            = toset(["portal", "job"])
  name                = "id-yotta-${each.key}-${local.env}-eus"
  location            = azurerm_resource_group.workload.location
  resource_group_name = azurerm_resource_group.workload.name
  tags                = local.tags
}
resource "azurerm_role_assignment" "pull" {
  for_each             = azurerm_user_assigned_identity.app
  scope                = data.azurerm_container_registry.shared.id
  role_definition_name = "AcrPull"
  principal_id         = each.value.principal_id
  principal_type       = "ServicePrincipal"
}
