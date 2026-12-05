output "resource_group_name" {
  value = azurerm_kubernetes_cluster.aks.resource_group_name
}

output "aks_name" {
  value = azurerm_kubernetes_cluster.aks.name
}

output "aks_id" {
  value = azurerm_kubernetes_cluster.aks.id
}

output "oidc_issuer_url" {
  value = azurerm_kubernetes_cluster.aks.oidc_issuer_url
}

output "internal_lb_subnet_name" {
  value = data.azurerm_subnet.aks["internal_lb"].name
}
