resource "azurerm_resource_group" "aks_snapshots" {
  for_each = var.aks_backup

  name     = "${local.prefix}-rsgp-snap-${local.spokes[each.key]}"
  location = local.location
  tags     = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_data_protection_backup_vault" "aks" {
  for_each = var.aks_backup

  name                = "${local.prefix}-bv-${local.spokes[each.key]}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = local.location
  datastore_type      = "VaultStore"
  redundancy          = "LocallyRedundant"
  tags                = azurerm_resource_group.workload[each.key].tags

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_data_protection_backup_policy_kubernetes_cluster" "aks" {
  for_each = var.aks_backup

  name                = "aks-daily-30d"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  vault_name          = azurerm_data_protection_backup_vault.aks[each.key].name
  time_zone           = "UTC"

  backup_repeating_time_intervals = ["R/${each.value.start_time}/P1D"]

  default_retention_rule {
    life_cycle {
      duration        = "P30D"
      data_store_type = "OperationalStore"
    }
  }
}

resource "azurerm_storage_container" "aks_backup" {
  for_each = var.aks_backup

  name                  = "aks-backup"
  storage_account_id    = azurerm_storage_account.aks_backup[each.key].id
  container_access_type = "private"
}

resource "azurerm_storage_account" "aks_backup" {
  for_each = var.aks_backup

  name                            = "hin${var.name_suffix}backup${local.spokes[each.key]}"
  resource_group_name             = azurerm_resource_group.workload[each.key].name
  location                        = local.location
  account_tier                    = "Standard"
  account_kind                    = "StorageV2"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  public_network_access_enabled   = true
  default_to_oauth_authentication = true
  tags                            = azurerm_resource_group.workload[each.key].tags

  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]

    private_link_access {
      endpoint_resource_id = azurerm_data_protection_backup_vault.aks[each.key].id
      endpoint_tenant_id   = data.azurerm_client_config.current.tenant_id
    }
  }
}
