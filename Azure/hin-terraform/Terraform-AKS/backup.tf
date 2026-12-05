data "azurerm_client_config" "backup" {
  count = var.landing_zone_backup == null ? 0 : 1
}

resource "azurerm_kubernetes_cluster_extension" "backup" {
  count = var.landing_zone_backup == null ? 0 : 1

  name              = "azure-aks-backup"
  cluster_id        = azurerm_kubernetes_cluster.aks.id
  extension_type    = "Microsoft.DataProtection.Kubernetes"
  release_train     = "stable"
  release_namespace = "dataprotection-microsoft"

  configuration_settings = {
    "configuration.backupStorageLocation.bucket"                = var.landing_zone_backup.storage_container_name
    "configuration.backupStorageLocation.config.resourceGroup"  = var.landing_zone_backup.storage_group_name
    "configuration.backupStorageLocation.config.storageAccount" = var.landing_zone_backup.storage_name
    "configuration.backupStorageLocation.config.subscriptionId" = data.azurerm_client_config.backup[0].subscription_id
    "credentials.tenantId"                                      = data.azurerm_client_config.backup[0].tenant_id
  }

  depends_on = [azurerm_kubernetes_cluster_node_pool.workload]
}

resource "azurerm_kubernetes_cluster_trusted_access_role_binding" "backup" {
  count = var.landing_zone_backup == null ? 0 : 1

  name                  = "azure-backup"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.aks.id
  roles                 = ["Microsoft.DataProtection/backupVaults/backup-operator"]
  source_resource_id    = var.landing_zone_backup.vault_id
}

locals {
  backup_roles = var.landing_zone_backup == null ? {} : {
    extension-storage = {
      scope     = var.landing_zone_backup.storage_id
      role      = "Storage Blob Data Contributor"
      principal = azurerm_kubernetes_cluster_extension.backup[0].aks_assigned_identity[0].principal_id
    }
    vault-storage = {
      scope     = var.landing_zone_backup.storage_id
      role      = "Storage Blob Data Contributor"
      principal = var.landing_zone_backup.vault_principal_id
    }
    vault-cluster = {
      scope     = azurerm_kubernetes_cluster.aks.id
      role      = "Reader"
      principal = var.landing_zone_backup.vault_principal_id
    }
    vault-snapshot-reader = {
      scope     = var.landing_zone_backup.snapshot_group_id
      role      = "Reader"
      principal = var.landing_zone_backup.vault_principal_id
    }
    vault-snapshot-contributor = {
      scope     = var.landing_zone_backup.snapshot_group_id
      role      = "Disk Snapshot Contributor"
      principal = var.landing_zone_backup.vault_principal_id
    }
    vault-snapshot-data-operator = {
      scope     = var.landing_zone_backup.snapshot_group_id
      role      = "Data Operator for Managed Disks"
      principal = var.landing_zone_backup.vault_principal_id
    }
    cluster-snapshot = {
      scope     = var.landing_zone_backup.snapshot_group_id
      role      = "Contributor"
      principal = azurerm_user_assigned_identity.aks["control-plane"].principal_id
    }
  }
}

resource "azurerm_role_assignment" "backup" {
  for_each = local.backup_roles

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = each.value.principal
  principal_type       = "ServicePrincipal"
}

resource "azurerm_data_protection_backup_instance_kubernetes_cluster" "aks" {
  count = var.landing_zone_backup == null ? 0 : 1

  name                         = "aks-${local.name}"
  location                     = local.location
  vault_id                     = var.landing_zone_backup.vault_id
  kubernetes_cluster_id        = azurerm_kubernetes_cluster.aks.id
  snapshot_resource_group_name = var.landing_zone_backup.snapshot_group_name
  backup_policy_id             = var.landing_zone_backup.policy_id

  backup_datasource_parameters {
    cluster_scoped_resources_enabled = true
    volume_snapshot_enabled          = true
  }

  depends_on = [
    azurerm_kubernetes_cluster_trusted_access_role_binding.backup,
    azurerm_role_assignment.backup,
  ]
}
