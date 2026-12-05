locals {
  location = "southeastasia"
  name     = "${var.name_prefix}-${var.environment}"

  node_counts = {
    prod = { system = 3, app = 3, ai = 2 }
    dev  = { system = 2, app = 1, ai = 1 }
  }[var.environment]

  vm_size    = "Standard_D4s_v5"
  zones      = ["1", "2", "3"]
  os_disk_gb = 128
  tags = {
    Project     = "HIN Tech"
    Application = "Crosswise AI"
    Environment = var.environment
  }
}

data "azurerm_resource_group" "aks" {
  name = var.aks_resource_group_name
}

data "azurerm_virtual_network" "aks" {
  name                = var.network.vnet_name
  resource_group_name = var.network.resource_group_name
}

data "azurerm_subnet" "aks" {
  for_each = {
    nodes       = var.network.node_subnet_name
    internal_lb = var.network.internal_lb_subnet_name
  }

  name                 = each.value
  virtual_network_name = data.azurerm_virtual_network.aks.name
  resource_group_name  = var.network.resource_group_name
}

resource "azurerm_user_assigned_identity" "aks" {
  for_each = toset(["control-plane", "kubelet"])

  name                = "id-aks-${local.name}-${each.key}"
  location            = local.location
  resource_group_name = data.azurerm_resource_group.aks.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "aks_network" {
  scope                = data.azurerm_virtual_network.aks.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks["control-plane"].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "kubelet_operator" {
  scope                = azurerm_user_assigned_identity.aks["kubelet"].id
  role_definition_name = "Managed Identity Operator"
  principal_id         = azurerm_user_assigned_identity.aks["control-plane"].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                = var.acr_id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.aks["kubelet"].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_kubernetes_cluster" "aks" {
  name                = "aks-${local.name}"
  location            = local.location
  resource_group_name = data.azurerm_resource_group.aks.name
  dns_prefix          = "aks-${local.name}"
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Standard"
  tags                = local.tags

  private_cluster_enabled             = true
  private_dns_zone_id                 = "System"
  private_cluster_public_fqdn_enabled = false
  local_account_disabled              = true
  role_based_access_control_enabled   = true
  oidc_issuer_enabled                 = true
  workload_identity_enabled           = true

  azure_active_directory_role_based_access_control {
    admin_group_object_ids = var.aks_admin_group_object_ids
    azure_rbac_enabled     = true
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks["control-plane"].id]
  }

  kubelet_identity {
    client_id                 = azurerm_user_assigned_identity.aks["kubelet"].client_id
    object_id                 = azurerm_user_assigned_identity.aks["kubelet"].principal_id
    user_assigned_identity_id = azurerm_user_assigned_identity.aks["kubelet"].id
  }

  dynamic "oms_agent" {
    for_each = var.landing_zone_monitor == null ? [] : [var.landing_zone_monitor]
    content {
      log_analytics_workspace_id      = oms_agent.value.workspace_id
      msi_auth_for_monitoring_enabled = true
    }
  }

  dynamic "microsoft_defender" {
    for_each = try(var.landing_zone_monitor.defender_enabled, false) ? [var.landing_zone_monitor.workspace_id] : []
    content {
      log_analytics_workspace_id = microsoft_defender.value
    }
  }

  default_node_pool {
    name                         = "system"
    orchestrator_version         = var.kubernetes_version
    vnet_subnet_id               = data.azurerm_subnet.aks["nodes"].id
    vm_size                      = local.vm_size
    node_count                   = local.node_counts.system
    zones                        = local.zones
    os_disk_size_gb              = local.os_disk_gb
    os_disk_type                 = "Managed"
    max_pods                     = 30
    only_critical_addons_enabled = true

    upgrade_settings {
      max_surge = "1"
    }
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    load_balancer_sku   = "standard"
    outbound_type       = var.outbound_type

    pod_cidr       = var.pod_cidr
    service_cidr   = var.service_cidr
    dns_service_ip = cidrhost(var.service_cidr, 10)
  }

  lifecycle {
    precondition {
      condition     = data.azurerm_virtual_network.aks.location == local.location
      error_message = "AKS 虚拟网络必须位于 Southeast Asia（southeastasia）。"
    }
  }

  depends_on = [
    azurerm_role_assignment.aks_network,
    azurerm_role_assignment.kubelet_operator,
    azurerm_role_assignment.acr_pull,
  ]
}

resource "azurerm_kubernetes_cluster_node_pool" "workload" {
  for_each = {
    app = local.node_counts.app
    ai  = local.node_counts.ai
  }

  name                  = each.key
  kubernetes_cluster_id = azurerm_kubernetes_cluster.aks.id
  orchestrator_version  = var.kubernetes_version
  vnet_subnet_id        = data.azurerm_subnet.aks["nodes"].id
  mode                  = "User"
  vm_size               = local.vm_size
  node_count            = each.value
  zones                 = local.zones
  os_type               = "Linux"
  os_disk_size_gb       = local.os_disk_gb
  os_disk_type          = "Managed"
  max_pods              = 30
  tags                  = local.tags

  node_labels = {
    workload = each.key
  }

  upgrade_settings {
    max_surge = "1"
  }
}
