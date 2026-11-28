output "registry_login_server" { value = azurerm_container_registry.shared.login_server }
output "workspace_id" { value = azurerm_log_analytics_workspace.shared.id }
output "action_group_id" { value = azurerm_monitor_action_group.ops.id }
