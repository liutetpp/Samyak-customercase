resource "azurerm_container_registry" "shared" {
  name                          = "hin${var.name_suffix}acr"
  resource_group_name           = azurerm_resource_group.shared.name
  location                      = local.location
  sku                           = "Premium"
  admin_enabled                 = false
  public_network_access_enabled = false
  tags                          = azurerm_resource_group.shared.tags
}

resource "azurerm_storage_account" "workload" {
  for_each = local.spokes

  name                            = "hin${var.name_suffix}blob${each.value}"
  resource_group_name             = azurerm_resource_group.workload[each.key].name
  location                        = local.location
  account_tier                    = "Standard"
  account_kind                    = "StorageV2"
  account_replication_type        = "LRS"
  access_tier                     = "Hot"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  public_network_access_enabled   = false
  default_to_oauth_authentication = true
  tags                            = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_storage_container" "documents" {
  for_each = local.spokes

  name                  = "documents"
  storage_account_id    = azurerm_storage_account.workload[each.key].id
  container_access_type = "private"
}

resource "azurerm_key_vault" "workload" {
  for_each = local.spokes

  name                          = "hin-${var.name_suffix}-kv-${each.value}"
  resource_group_name           = azurerm_resource_group.workload[each.key].name
  location                      = local.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  soft_delete_retention_days    = 90
  purge_protection_enabled      = true
  public_network_access_enabled = false
  tags                          = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_cosmosdb_account" "workload" {
  for_each = local.spokes

  name                          = "hin-${var.name_suffix}-cosmos-${each.value}"
  resource_group_name           = azurerm_resource_group.workload[each.key].name
  location                      = local.location
  offer_type                    = "Standard"
  kind                          = "GlobalDocumentDB"
  minimal_tls_version           = "Tls12"
  public_network_access_enabled = false
  local_authentication_disabled = true
  tags                          = azurerm_resource_group.workload[each.key].tags

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = local.location
    failover_priority = 0
  }

  dynamic "capabilities" {
    for_each = each.key == "dev" ? ["EnableServerless"] : []
    content {
      name = capabilities.value
    }
  }

  backup {
    type                = each.key == "prod" ? "Continuous" : "Periodic"
    tier                = each.key == "prod" ? "Continuous7Days" : null
    interval_in_minutes = each.key == "dev" ? 240 : null
    retention_in_hours  = each.key == "dev" ? 8 : null
    storage_redundancy  = each.key == "dev" ? "Local" : null
  }
}

resource "azurerm_cosmosdb_sql_database" "workload" {
  for_each = local.spokes

  name                = "crosswise"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  account_name        = azurerm_cosmosdb_account.workload[each.key].name

  dynamic "autoscale_settings" {
    for_each = each.key == "prod" ? [4000] : []
    content {
      max_throughput = autoscale_settings.value
    }
  }
}

resource "azurerm_search_service" "workload" {
  for_each = var.enable_search ? local.spokes : {}

  name                          = "hin-${var.name_suffix}-search-${each.value}"
  resource_group_name           = azurerm_resource_group.workload[each.key].name
  location                      = local.location
  sku                           = "standard"
  replica_count                 = each.key == "prod" ? 2 : 1
  partition_count               = 1
  public_network_access_enabled = false
  local_authentication_enabled  = false
  authentication_failure_mode   = "http403"
  tags                          = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_resource_group" "model" {
  for_each = local.spokes

  name     = "${local.prefix}-rsgp-ai-${each.value}"
  location = local.openai_location
  tags     = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_cognitive_account" "openai" {
  for_each = local.spokes

  name                          = "hin-${var.name_suffix}-oai-${each.value}"
  resource_group_name           = azurerm_resource_group.model[each.key].name
  location                      = local.openai_location
  kind                          = "OpenAI"
  sku_name                      = "S0"
  custom_subdomain_name         = "hin-${var.name_suffix}-oai-${each.value}"
  public_network_access_enabled = false
  local_auth_enabled            = false
  tags                          = azurerm_resource_group.model[each.key].tags
}

resource "azurerm_cognitive_deployment" "openai" {
  for_each = var.openai_models

  name                 = each.value.deployment_name
  cognitive_account_id = azurerm_cognitive_account.openai[each.key].id
  rai_policy_name      = each.value.rai_policy_name

  model {
    format  = "OpenAI"
    name    = each.value.catalog_name
    version = each.value.catalog_version
  }

  sku {
    name     = "GlobalStandard"
    capacity = each.value.capacity
  }
}
