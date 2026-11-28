# Filter on the resource name because both environments use the same workspace.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "failed_job" {
  count                 = var.images == null ? 0 : 1
  name                  = "alert-yotta-job-failures-${local.env}"
  resource_group_name   = azurerm_resource_group.workload.name
  location              = azurerm_resource_group.workload.location
  scopes                = [data.azurerm_log_analytics_workspace.shared.id]
  severity              = 2
  evaluation_frequency  = "PT5M"
  window_duration       = "PT15M"
  skip_query_validation = true # The system table appears after the environment first emits logs.
  criteria {
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 0
    query                   = <<-KQL
      ContainerAppSystemLogs_CL
      | where ContainerJobName_s =~ "${azurerm_container_app_job.billing[0].name}"
      | where Reason_s =~ "JobExecutionFailed"
    KQL
  }
  action { action_groups = [data.azurerm_monitor_action_group.ops.id] }
  tags = local.tags
}

resource "azurerm_monitor_diagnostic_setting" "postgres" {
  name                       = "diag-yotta-postgres-${local.env}"
  target_resource_id         = azurerm_postgresql_flexible_server.billing.id
  log_analytics_workspace_id = data.azurerm_log_analytics_workspace.shared.id
  enabled_log { category = "PostgreSQLLogs" }
}
resource "azurerm_monitor_diagnostic_setting" "search" {
  count                      = local.prod ? 1 : 0
  name                       = "diag-yotta-search-prod"
  target_resource_id         = azurerm_search_service.rules[0].id
  log_analytics_workspace_id = data.azurerm_log_analytics_workspace.shared.id
  enabled_log { category = "OperationLogs" }
}
resource "azurerm_monitor_metric_alert" "portal_errors" {
  count               = var.images == null ? 0 : 1
  name                = "alert-yotta-portal-5xx-${local.env}"
  resource_group_name = azurerm_resource_group.workload.name
  scopes              = [azurerm_container_app.portal[0].id]
  severity            = 2
  frequency           = "PT1M"
  window_size         = "PT5M"
  criteria {
    metric_namespace = "Microsoft.App/containerApps"
    metric_name      = "Requests"
    aggregation      = "Total"
    operator         = "GreaterThanOrEqual"
    threshold        = 5
    dimension {
      name     = "statusCodeCategory"
      operator = "Include"
      values   = ["5xx"]
    }
  }
  action { action_group_id = data.azurerm_monitor_action_group.ops.id }
  tags = local.tags
}
resource "azurerm_monitor_metric_alert" "model_throttled" {
  count               = local.prod ? 1 : 0
  name                = "alert-yotta-openai-429-prod"
  resource_group_name = azurerm_resource_group.workload.name
  scopes              = [azurerm_cognitive_account.ai[0].id]
  severity            = 2
  frequency           = "PT1M"
  window_size         = "PT5M"
  criteria {
    metric_namespace = "Microsoft.CognitiveServices/accounts"
    metric_name      = "AzureOpenAIRequests"
    aggregation      = "Total"
    operator         = "GreaterThanOrEqual"
    threshold        = 5
    dimension {
      name     = "StatusCode"
      operator = "Include"
      values   = ["429"]
    }
  }
  action { action_group_id = data.azurerm_monitor_action_group.ops.id }
  tags = local.tags
}
