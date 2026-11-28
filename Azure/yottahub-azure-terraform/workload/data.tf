resource "azurerm_storage_account" "billing" {
  name                            = "styottabill${local.env}eus01${local.suffix}"
  location                        = azurerm_resource_group.workload.location
  resource_group_name             = azurerm_resource_group.workload.name
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  access_tier                     = "Hot"
  public_network_access_enabled   = false
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  min_tls_version                 = "TLS1_2"
  blob_properties {
    versioning_enabled = true
    delete_retention_policy { days = 14 }
    container_delete_retention_policy { days = 14 }
  }
  tags = local.tags
}
resource "azurerm_storage_container" "raw" {
  name                  = "raw-bills"
  storage_account_id    = azurerm_storage_account.billing.id
  container_access_type = "private"
}
resource "azurerm_role_assignment" "job_blob" {
  scope                = azurerm_storage_container.raw.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.app["job"].principal_id
  principal_type       = "ServicePrincipal"
}
resource "azurerm_key_vault" "workload" {
  name                       = "kv-yotta-${local.env}-eus-01${local.suffix}"
  location                   = azurerm_resource_group.workload.location
  resource_group_name        = azurerm_resource_group.workload.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  purge_protection_enabled   = true
  soft_delete_retention_days = 90
  rbac_authorization_enabled = true
  tags                       = local.tags
}
resource "azurerm_postgresql_flexible_server" "billing" {
  name                          = "psql-yotta-${local.env}-eus-01${local.suffix}"
  location                      = azurerm_resource_group.workload.location
  resource_group_name           = azurerm_resource_group.workload.name
  version                       = "16"
  zone                          = var.postgres_zone
  sku_name                      = local.prod ? "GP_Standard_D16ds_v5" : "GP_Standard_D4ds_v5"
  storage_mb                    = local.prod ? 2097152 : 524288
  delegated_subnet_id           = azurerm_subnet.db.id
  private_dns_zone_id           = azurerm_private_dns_zone.zone["db"].id
  public_network_access_enabled = false
  backup_retention_days         = local.prod ? 35 : 7
  authentication {
    active_directory_auth_enabled = true
    password_auth_enabled         = false
    tenant_id                     = data.azurerm_client_config.current.tenant_id
  }
  dynamic "high_availability" {
    for_each = local.prod ? [1] : []
    content {
      mode                      = "ZoneRedundant"
      standby_availability_zone = var.postgres_standby_zone
    }
  }
  tags       = local.tags
  depends_on = [azurerm_private_dns_zone_virtual_network_link.workload]
}
resource "azurerm_postgresql_flexible_server_active_directory_administrator" "group" {
  server_name         = azurerm_postgresql_flexible_server.billing.name
  resource_group_name = azurerm_resource_group.workload.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  object_id           = var.postgres_admin.object_id
  principal_name      = var.postgres_admin.group_name
  principal_type      = "Group"
}
resource "azurerm_postgresql_flexible_server_database" "billing" {
  name      = "billing"
  server_id = azurerm_postgresql_flexible_server.billing.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}
