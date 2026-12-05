locals {
  aks_resource_alerts = {
    cpu    = { metric = "node_cpu_usage_percentage", threshold = 80 }
    memory = { metric = "node_memory_working_set_percentage", threshold = 70 }
  }
}

resource "azurerm_monitor_diagnostic_setting" "control_plane" {
  count = var.landing_zone_monitor == null ? 0 : 1

  name                       = "workspace-and-audit-archive"
  target_resource_id         = azurerm_kubernetes_cluster.aks.id
  log_analytics_workspace_id = var.landing_zone_monitor.workspace_id
  storage_account_id         = var.landing_zone_monitor.archive_storage_id

  enabled_log {
    category = "kube-audit-admin"
  }

  enabled_log {
    category = "kube-apiserver"
  }
}

resource "azurerm_monitor_metric_alert" "node_utilization" {
  for_each = try(var.landing_zone_monitor.action_group_id != null, false) ? local.aks_resource_alerts : {}

  name                = "aks-${local.name}-node-${each.key}"
  resource_group_name = data.azurerm_resource_group.aks.name
  scopes              = [azurerm_kubernetes_cluster.aks.id]
  frequency           = "PT5M"
  window_size         = "PT15M"
  severity            = 2
  tags                = local.tags

  criteria {
    metric_namespace = "Microsoft.ContainerService/managedClusters"
    metric_name      = each.value.metric
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = each.value.threshold

    dimension {
      name     = "node"
      operator = "Include"
      values   = ["*"]
    }
  }

  action {
    action_group_id = var.landing_zone_monitor.action_group_id
  }
}

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "container_exit" {
  count = try(var.landing_zone_monitor.action_group_id != null, false) ? 1 : 0

  name                  = "aks-${local.name}-container-exit"
  location              = local.location
  resource_group_name   = data.azurerm_resource_group.aks.name
  scopes                = [var.landing_zone_monitor.workspace_id]
  evaluation_frequency  = "PT5M"
  window_duration       = "PT15M"
  severity              = 2
  skip_query_validation = true
  tags                  = local.tags

  criteria {
    query                   = <<-KQL
      KubePodInventory
      | where _ResourceId =~ "${azurerm_kubernetes_cluster.aks.id}"
      | summarize arg_max(TimeGenerated, ContainerStatus, ContainerStatusReason) by Namespace, Name, ContainerName
      | where ContainerStatus =~ "terminated" or ContainerStatusReason in~ ("OOMKilled", "CrashLoopBackOff")
      | project TimeGenerated, Namespace, Name, ContainerName
    KQL
    operator                = "GreaterThan"
    threshold               = 0
    time_aggregation_method = "Count"

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [var.landing_zone_monitor.action_group_id]
  }
}
