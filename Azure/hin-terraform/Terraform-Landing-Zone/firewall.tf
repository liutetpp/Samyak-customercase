resource "azurerm_public_ip" "firewall" {
  name                = "${local.prefix}-pip-afw"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  sku                 = "Standard"
  allocation_method   = "Static"
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_firewall_policy" "hub" {
  name                     = "${local.prefix}-afwp-hub"
  resource_group_name      = azurerm_resource_group.shared.name
  location                 = local.location
  sku                      = "Standard"
  threat_intelligence_mode = "Alert"
  tags                     = azurerm_resource_group.shared.tags
}

resource "azurerm_firewall" "hub" {
  name                = "${local.prefix}-afw-hub"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  sku_name            = "AZFW_VNet"
  sku_tier            = "Standard"
  firewall_policy_id  = azurerm_firewall_policy.hub.id
  tags                = azurerm_resource_group.shared.tags

  ip_configuration {
    name                 = "firewall"
    subnet_id            = azurerm_subnet.hub["firewall"].id
    public_ip_address_id = azurerm_public_ip.firewall.id
  }
}

resource "azurerm_firewall_policy_rule_collection_group" "egress" {
  name               = "aks-egress"
  firewall_policy_id = azurerm_firewall_policy.hub.id
  priority           = 300

  application_rule_collection {
    name     = "allow-platform"
    priority = 100
    action   = "Allow"

    rule {
      name                  = "aks-platform"
      source_addresses      = [for cfg in var.spoke_networks : cfg.nodes]
      destination_fqdn_tags = ["AzureKubernetesService"]
      protocols {
        type = "Https"
        port = 443
      }
    }

    rule {
      name = "identity-and-monitoring"
      source_addresses = concat(
        [for cfg in var.spoke_networks : cfg.nodes],
        [for env in keys(var.functions) : var.spoke_networks[env].functions],
      )
      destination_fqdns = ["login.microsoftonline.com", "*.monitor.azure.com", "*.opinsights.azure.com", "dc.services.visualstudio.com"]
      protocols {
        type = "Https"
        port = 443
      }
    }

    dynamic "rule" {
      for_each = length(var.approved_egress_fqdns) > 0 ? [var.approved_egress_fqdns] : []
      content {
        name = "approved-application-endpoints"
        source_addresses = concat(
          [for cfg in var.spoke_networks : cfg.nodes],
          [for env in keys(var.functions) : var.spoke_networks[env].functions],
        )
        destination_fqdns = rule.value
        protocols {
          type = "Https"
          port = 443
        }
      }
    }
  }
}

resource "azurerm_route_table" "spoke" {
  for_each = local.spokes

  name                = "${local.prefix}-rt-${each.value}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = local.location
  tags                = azurerm_resource_group.workload[each.key].tags

  route {
    name                   = "default-via-firewall"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = azurerm_firewall.hub.ip_configuration[0].private_ip_address
  }
}

resource "azurerm_subnet_route_table_association" "aks" {
  for_each = local.spokes

  subnet_id      = azurerm_subnet.spoke["${each.key}/node-subnet"].id
  route_table_id = azurerm_route_table.spoke[each.key].id

  depends_on = [
    azurerm_virtual_network_peering.spoke_to_hub,
    azurerm_firewall_policy_rule_collection_group.egress,
  ]
}

resource "azurerm_subnet_route_table_association" "function" {
  for_each = var.functions

  subnet_id      = azurerm_subnet.spoke["${each.key}/snet-functions"].id
  route_table_id = azurerm_route_table.spoke[each.key].id

  depends_on = [
    azurerm_virtual_network_peering.spoke_to_hub,
    azurerm_firewall_policy_rule_collection_group.egress,
  ]
}
