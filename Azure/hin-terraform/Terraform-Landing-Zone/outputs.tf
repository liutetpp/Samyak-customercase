output "aks_inputs" {
  description = "按环境提供 Terraform-AKS 所需的资源名称和 ID。"
  value = {
    for env in keys(local.spokes) : env => {
      environment             = env
      aks_resource_group_name = azurerm_resource_group.workload[env].name
      acr_id                  = azurerm_container_registry.shared.id
      outbound_type           = "userDefinedRouting"
      network = {
        resource_group_name     = azurerm_resource_group.workload[env].name
        vnet_name               = azurerm_virtual_network.spoke[env].name
        node_subnet_name        = azurerm_subnet.spoke["${env}/node-subnet"].name
        internal_lb_subnet_name = azurerm_subnet.spoke["${env}/internal-lb-subnet"].name
      }
      landing_zone_monitor = {
        workspace_id       = azurerm_log_analytics_workspace.shared.id
        archive_storage_id = azurerm_storage_account.diagnostics.id
        action_group_id    = try(azurerm_monitor_action_group.operations[0].id, null)
        defender_enabled   = var.enable_defender_for_containers
      }
      landing_zone_backup = contains(keys(var.aks_backup), env) ? {
        vault_id               = azurerm_data_protection_backup_vault.aks[env].id
        vault_principal_id     = azurerm_data_protection_backup_vault.aks[env].identity[0].principal_id
        policy_id              = azurerm_data_protection_backup_policy_kubernetes_cluster.aks[env].id
        snapshot_group_id      = azurerm_resource_group.aks_snapshots[env].id
        snapshot_group_name    = azurerm_resource_group.aks_snapshots[env].name
        storage_id             = azurerm_storage_account.aks_backup[env].id
        storage_name           = azurerm_storage_account.aks_backup[env].name
        storage_group_name     = azurerm_resource_group.workload[env].name
        storage_container_name = azurerm_storage_container.aks_backup[env].name
      } : null
    }
  }
}

output "shared_network" {
  value = {
    hub_vnet_id             = azurerm_virtual_network.hub.id
    firewall_private_ip     = azurerm_firewall.hub.ip_configuration[0].private_ip_address
    dns_resolver_inbound_ip = azurerm_private_dns_resolver_inbound_endpoint.hub.ip_configurations[0].private_ip_address
  }
}

output "workload_services" {
  value = {
    for env in keys(local.spokes) : env => {
      storage_account_name = azurerm_storage_account.workload[env].name
      cosmosdb_endpoint    = azurerm_cosmosdb_account.workload[env].endpoint
      key_vault_uri        = azurerm_key_vault.workload[env].vault_uri
      openai_endpoint      = azurerm_cognitive_account.openai[env].endpoint
      openai_deployment    = try(azurerm_cognitive_deployment.openai[env].name, null)
      search_service_name  = try(azurerm_search_service.workload[env].name, null)
      functions_host       = try(azurerm_function_app_flex_consumption.workload[env].default_hostname, null)
      apim_gateway_url     = azurerm_api_management.workload[env].gateway_url
    }
  }
}

output "application_gateway_public_ip" {
  value = try(azurerm_public_ip.appgw[0].ip_address, null)
}
