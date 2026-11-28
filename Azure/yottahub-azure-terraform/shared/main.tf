locals {
  tags = { customer = "YOTTAHUB", project = "multicloud-billing", environment = "shared", managed_by = "terraform" }
}

resource "azurerm_resource_group" "shared" {
  name     = "rg-yotta-shared-eus"
  location = "eastus"
  tags     = local.tags
}

resource "azurerm_container_registry" "shared" {
  name                = var.registry_name
  resource_group_name = azurerm_resource_group.shared.name
  location            = azurerm_resource_group.shared.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}

resource "azurerm_log_analytics_workspace" "shared" {
  name                = "log-yotta-bill-eus-01"
  resource_group_name = azurerm_resource_group.shared.name
  location            = azurerm_resource_group.shared.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_monitor_action_group" "ops" {
  name                = "ag-yotta-ops-eus"
  resource_group_name = azurerm_resource_group.shared.name
  short_name          = "yotta-ops"
  email_receiver {
    name                    = "billing-operations"
    email_address           = var.operations_email
    use_common_alert_schema = true
  }
  tags = local.tags
}
