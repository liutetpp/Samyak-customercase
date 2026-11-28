resource "azurerm_virtual_network" "workload" {
  name                = "vnet-yotta-${local.env}-eus"
  location            = azurerm_resource_group.workload.location
  resource_group_name = azurerm_resource_group.workload.name
  address_space       = ["${local.prefix}.0.0/16"]
  tags                = local.tags
}
resource "azurerm_subnet" "app" {
  name                 = "snet-aca"
  virtual_network_name = azurerm_virtual_network.workload.name
  resource_group_name  = azurerm_resource_group.workload.name
  address_prefixes     = ["${local.prefix}.1.0/24"]
  delegation {
    name = "aca"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}
resource "azurerm_subnet" "db" {
  name                 = "snet-db"
  virtual_network_name = azurerm_virtual_network.workload.name
  resource_group_name  = azurerm_resource_group.workload.name
  address_prefixes     = ["${local.prefix}.2.0/27"]
  delegation {
    name = "postgres"
    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}
resource "azurerm_subnet" "pe" {
  name                 = "snet-pe"
  virtual_network_name = azurerm_virtual_network.workload.name
  resource_group_name  = azurerm_resource_group.workload.name
  address_prefixes     = ["${local.prefix}.3.0/27"]
}
locals {
  zones = merge({ blob = "privatelink.blob.core.windows.net", db = "${local.env}.private.postgres.database.azure.com" }, local.prod ? {
    openai = "privatelink.openai.azure.com", cognitive = "privatelink.cognitiveservices.azure.com", foundry = "privatelink.services.ai.azure.com", search = "privatelink.search.windows.net"
  } : {})
}
resource "azurerm_private_dns_zone" "zone" {
  for_each            = local.zones
  name                = each.value
  resource_group_name = azurerm_resource_group.workload.name
  tags                = local.tags
}
resource "azurerm_private_dns_zone_virtual_network_link" "workload" {
  for_each              = azurerm_private_dns_zone.zone
  name                  = "link-yotta-${local.env}-${each.key}"
  resource_group_name   = azurerm_resource_group.workload.name
  private_dns_zone_name = each.value.name
  virtual_network_id    = azurerm_virtual_network.workload.id
  registration_enabled  = false
  tags                  = local.tags
}
