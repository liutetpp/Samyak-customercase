locals {
  policy_target_groups = merge(
    { shared = azurerm_resource_group.shared.id },
    { for env in keys(local.spokes) : env => azurerm_resource_group.workload[env].id },
    { for env in keys(local.spokes) : "model-${env}" => azurerm_resource_group.model[env].id },
  )

  budget_notifications = {
    actual-80    = { threshold = 80, type = "Actual" }
    actual-100   = { threshold = 100, type = "Actual" }
    forecast-100 = { threshold = 100, type = "Forecasted" }
  }
}

resource "azurerm_resource_group_policy_assignment" "baseline" {
  for_each = var.policy_initiative_id == null ? {} : local.policy_target_groups

  name                 = "hin-security-baseline"
  resource_group_id    = each.value
  policy_definition_id = var.policy_initiative_id
  parameters           = var.policy_parameters_json
  display_name         = "HIN Tech security baseline"
  enforce              = false
}

resource "azurerm_role_assignment" "operations" {
  for_each = var.resource_group_roles

  scope                = local.policy_target_groups[each.value.target_group]
  role_definition_name = each.value.role
  principal_id         = each.value.principal_id
  principal_type       = "Group"
}

resource "azurerm_security_center_subscription_pricing" "containers" {
  count = var.enable_defender_for_containers ? 1 : 0

  tier          = "Standard"
  resource_type = "Containers"
}

resource "azurerm_consumption_budget_resource_group" "model" {
  for_each = var.model_budgets

  name              = "crosswise-model-monthly"
  resource_group_id = azurerm_resource_group.model[each.key].id
  amount            = each.value.amount
  time_grain        = "Monthly"

  time_period {
    start_date = each.value.start_date
  }

  dynamic "notification" {
    for_each = local.budget_notifications
    content {
      enabled        = true
      threshold      = notification.value.threshold
      threshold_type = notification.value.type
      operator       = "GreaterThanOrEqualTo"
      contact_emails = var.notification_emails
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.notification_emails) > 0
      error_message = "配置模型预算时，至少填一个获批的通知邮箱。"
    }
  }
}

resource "azurerm_consumption_budget_subscription" "project" {
  count = var.project_monthly_budget == null ? 0 : 1

  name            = "hin-tech-monthly"
  subscription_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"
  amount          = var.project_monthly_budget.amount
  time_grain      = "Monthly"

  time_period {
    start_date = var.project_monthly_budget.start_date
  }

  filter {
    tag {
      name   = "Project"
      values = [local.tags.Project]
    }
  }

  dynamic "notification" {
    for_each = local.budget_notifications
    content {
      enabled        = true
      threshold      = notification.value.threshold
      threshold_type = notification.value.type
      operator       = "GreaterThanOrEqualTo"
      contact_emails = var.notification_emails
    }
  }

  lifecycle {
    precondition {
      condition     = length(var.notification_emails) > 0
      error_message = "启用项目预算时，至少填一个获批的通知邮箱。"
    }
  }
}

resource "azurerm_monitor_aad_diagnostic_setting" "entra" {
  count = var.entra_audit_event_hub == null ? 0 : 1

  name                           = "hin-entra-audit"
  eventhub_name                  = var.entra_audit_event_hub.name
  eventhub_authorization_rule_id = var.entra_audit_event_hub.authorization_rule_id

  enabled_log {
    category = "AuditLogs"
  }

  enabled_log {
    category = "SignInLogs"
  }
}
