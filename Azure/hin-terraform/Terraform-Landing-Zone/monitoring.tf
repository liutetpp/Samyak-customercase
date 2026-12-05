resource "azurerm_log_analytics_workspace" "shared" {
  name                = "${local.prefix}-log-shr"
  location            = local.location
  resource_group_name = azurerm_resource_group.shared.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_application_insights" "workload" {
  for_each = local.spokes

  name                = "${local.prefix}-appi-${each.value}"
  location            = local.location
  resource_group_name = azurerm_resource_group.workload[each.key].name
  application_type    = "web"
  workspace_id        = azurerm_log_analytics_workspace.shared.id
  tags                = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_storage_account" "diagnostics" {
  name                            = "hin${var.name_suffix}diag"
  resource_group_name             = azurerm_resource_group.shared.name
  location                        = local.location
  account_tier                    = "Standard"
  account_kind                    = "StorageV2"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  default_to_oauth_authentication = true
  public_network_access_enabled   = true
  tags                            = azurerm_resource_group.shared.tags

  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]
  }
}

resource "azurerm_storage_management_policy" "diagnostics" {
  storage_account_id = azurerm_storage_account.diagnostics.id

  rule {
    name    = "retain-audit-logs-two-years"
    enabled = true

    filters {
      blob_types   = ["appendBlob", "blockBlob"]
      prefix_match = ["insights-logs-", "insights-metrics-"]
    }

    actions {
      base_blob {
        delete_after_days_since_modification_greater_than = 730
      }
    }
  }
}

resource "azurerm_monitor_action_group" "operations" {
  count = length(var.notification_emails) > 0 ? 1 : 0

  name                = "${local.prefix}-ag-ops"
  resource_group_name = azurerm_resource_group.shared.name
  short_name          = "hin-ops"
  tags                = azurerm_resource_group.shared.tags

  dynamic "email_receiver" {
    for_each = toset(var.notification_emails)
    content {
      name                    = "operations-${substr(sha256(email_receiver.key), 0, 8)}"
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }
}

locals {
  audit_targets = merge(
    {
      firewall = { id = azurerm_firewall.hub.id, logs = ["AzureFirewallApplicationRule", "AzureFirewallNetworkRule"] }
      acr      = { id = azurerm_container_registry.shared.id, logs = ["ContainerRegistryLoginEvents", "ContainerRegistryRepositoryEvents"] }
    },
    merge([
      for env in keys(local.spokes) : {
        "cosmos-${env}" = { id = azurerm_cosmosdb_account.workload[env].id, logs = ["ControlPlaneRequests"] }
        "kv-${env}"     = { id = azurerm_key_vault.workload[env].id, logs = ["AuditEvent"] }
        "blob-${env}"   = { id = "${azurerm_storage_account.workload[env].id}/blobServices/default", logs = ["StorageRead", "StorageWrite", "StorageDelete"] }
        "apim-${env}"   = { id = azurerm_api_management.workload[env].id, logs = ["GatewayLogs"] }
      }
    ]...),
    var.application_gateway == null ? {} : {
      appgw = { id = azurerm_application_gateway.prod[0].id, logs = ["ApplicationGatewayAccessLog", "ApplicationGatewayFirewallLog"] }
    },
  )
}

resource "azurerm_monitor_diagnostic_setting" "audit" {
  for_each = local.audit_targets

  name                       = "workspace-and-audit-archive"
  target_resource_id         = each.value.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.shared.id
  storage_account_id         = azurerm_storage_account.diagnostics.id

  dynamic "enabled_log" {
    for_each = toset(each.value.logs)
    content {
      category = enabled_log.value
    }
  }
}

resource "azurerm_monitor_diagnostic_setting" "openai_metrics" {
  for_each = local.spokes

  name                       = "openai-metrics"
  target_resource_id         = azurerm_cognitive_account.openai[each.key].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.shared.id

  enabled_metric {
    category = "AllMetrics"
  }
}
