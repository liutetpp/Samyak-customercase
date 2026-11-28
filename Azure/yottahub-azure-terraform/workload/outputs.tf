output "resource_group_name" { value = azurerm_resource_group.workload.name }
output "environment_id" { value = azurerm_container_app_environment.billing.id }
output "portal_fqdn" { value = try(azurerm_container_app.portal[0].ingress[0].fqdn, null) }
output "job_name" { value = try(azurerm_container_app_job.billing[0].name, null) }
output "database_fqdn" { value = azurerm_postgresql_flexible_server.billing.fqdn }
output "private_endpoints" { value = { for k, v in local.endpoints : k => v.ip } }
output "identities" {
  value = { for k, v in azurerm_user_assigned_identity.app : k => {
    name = v.name, client_id = v.client_id, principal_id = v.principal_id
  } }
}
output "ai_endpoints" { value = local.portal_ai_env }
