locals {
  location        = "southeastasia"
  openai_location = "eastus"
  prefix          = "hin-${var.name_suffix}"

  spokes = {
    prod = "prd"
    dev  = "dev"
  }

  tags = {
    Project     = "HIN Tech"
    Application = "Crosswise AI"
    Department  = var.department
    Owner       = var.resource_owner
  }

  hub_subnets = merge({
    ingress  = { name = "snet-appgw", cidr = var.hub_network.ingress }
    firewall = { name = "AzureFirewallSubnet", cidr = var.hub_network.firewall }
    dns      = { name = "snet-dns-inbound", cidr = var.hub_network.dns }
    shared   = { name = "snet-private-endpoints", cidr = var.hub_network.private_endpoints }
    }, var.enable_bastion ? {
    bastion = { name = "AzureBastionSubnet", cidr = var.hub_network.bastion }
  } : {})

  spoke_subnets = merge([
    for env, cfg in var.spoke_networks : {
      for key, cidr in {
        "node-subnet"        = cfg.nodes
        "internal-lb-subnet" = cfg.internal_lb
        "snet-apim"          = cfg.apim
        "snet-private-data"  = cfg.private_endpoints
        "snet-functions"     = cfg.functions
      } : "${env}/${key}" => { env = env, name = key, cidr = cidr }
    }
  ]...)

  subnet_delegations = {
    "prod/snet-apim"      = "Microsoft.Web/serverFarms"
    "prod/snet-functions" = "Microsoft.App/environments"
    "dev/snet-functions"  = "Microsoft.App/environments"
  }
}

resource "azurerm_resource_group" "shared" {
  name     = "${local.prefix}-rsgp-shr"
  location = local.location
  tags     = merge(local.tags, { Environment = "shared" })
}

resource "azurerm_resource_group" "workload" {
  for_each = local.spokes
  name     = "${local.prefix}-rsgp-${each.value}"
  location = local.location
  tags     = merge(local.tags, { Environment = each.key })
}

resource "azurerm_virtual_network" "hub" {
  name                = "${local.prefix}-vnet-hub"
  location            = local.location
  resource_group_name = azurerm_resource_group.shared.name
  address_space       = [var.hub_network.address_space]
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_subnet" "hub" {
  for_each = local.hub_subnets

  name                 = each.value.name
  address_prefixes     = [each.value.cidr]
  resource_group_name  = azurerm_resource_group.shared.name
  virtual_network_name = azurerm_virtual_network.hub.name

  dynamic "delegation" {
    for_each = each.key == "dns" ? ["Microsoft.Network/dnsResolvers"] : []
    content {
      name = "dns-resolver"
      service_delegation {
        name    = delegation.value
        actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
      }
    }
  }
}

resource "azurerm_virtual_network" "spoke" {
  for_each = local.spokes

  name                = "${local.prefix}-vnet-${each.value}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = local.location
  address_space       = var.spoke_networks[each.key].address_spaces
  tags                = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_subnet" "spoke" {
  for_each = local.spoke_subnets

  name                 = each.value.name
  address_prefixes     = [each.value.cidr]
  resource_group_name  = azurerm_resource_group.workload[each.value.env].name
  virtual_network_name = azurerm_virtual_network.spoke[each.value.env].name

  dynamic "delegation" {
    for_each = contains(keys(local.subnet_delegations), each.key) ? [local.subnet_delegations[each.key]] : []
    content {
      name = "service"
      service_delegation {
        name = delegation.value
      }
    }
  }
}

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  for_each = local.spokes

  name                      = "hub-to-${each.key}"
  resource_group_name       = azurerm_resource_group.shared.name
  virtual_network_name      = azurerm_virtual_network.hub.name
  remote_virtual_network_id = azurerm_virtual_network.spoke[each.key].id
  allow_forwarded_traffic   = true
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  for_each = local.spokes

  name                      = "${each.key}-to-hub"
  resource_group_name       = azurerm_resource_group.workload[each.key].name
  virtual_network_name      = azurerm_virtual_network.spoke[each.key].name
  remote_virtual_network_id = azurerm_virtual_network.hub.id
  allow_forwarded_traffic   = true

  depends_on = [azurerm_virtual_network_peering.hub_to_spoke]
}

resource "azurerm_network_security_group" "workload" {
  for_each = {
    for k, v in local.spoke_subnets : k => v
    if contains(["node-subnet", "internal-lb-subnet", "snet-apim", "snet-functions"], v.name)
  }

  name                = "${local.prefix}-nsg-${each.value.env}-${each.value.name}"
  resource_group_name = azurerm_resource_group.workload[each.value.env].name
  location            = local.location
  tags                = azurerm_resource_group.workload[each.value.env].tags
}

resource "azurerm_subnet_network_security_group_association" "workload" {
  for_each = azurerm_network_security_group.workload

  subnet_id                 = azurerm_subnet.spoke[each.key].id
  network_security_group_id = each.value.id
}

resource "azurerm_network_security_group" "ingress" {
  name                = "${local.prefix}-nsg-ingress"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  tags                = azurerm_resource_group.shared.tags

  security_rule {
    name                       = "A-TCP-Internet-443"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    source_address_prefix      = "Internet"
    destination_port_range     = "443"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "A-TCP-GatewayManager-65200-65535"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    source_address_prefix      = "GatewayManager"
    destination_port_range     = "65200-65535"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "ingress" {
  subnet_id                 = azurerm_subnet.hub["ingress"].id
  network_security_group_id = azurerm_network_security_group.ingress.id
}

resource "azurerm_network_security_rule" "apim_control_plane" {
  name                        = "A-TCP-ApiManagement-3443"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "ApiManagement"
  source_port_range           = "*"
  destination_address_prefix  = var.spoke_networks.dev.apim
  destination_port_range      = "3443"
  resource_group_name         = azurerm_resource_group.workload["dev"].name
  network_security_group_name = azurerm_network_security_group.workload["dev/snet-apim"].name
}

resource "azurerm_network_security_rule" "apim_health_probe" {
  name                        = "A-TCP-AzureLoadBalancer-6390"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "AzureLoadBalancer"
  source_port_range           = "*"
  destination_address_prefix  = var.spoke_networks.dev.apim
  destination_port_range      = "6390"
  resource_group_name         = azurerm_resource_group.workload["dev"].name
  network_security_group_name = azurerm_network_security_group.workload["dev/snet-apim"].name
}

resource "azurerm_private_dns_resolver" "hub" {
  name                = "${local.prefix}-dnsr-hub"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  virtual_network_id  = azurerm_virtual_network.hub.id
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_private_dns_resolver_inbound_endpoint" "hub" {
  name                    = "inbound-hub"
  private_dns_resolver_id = azurerm_private_dns_resolver.hub.id
  location                = local.location

  ip_configurations {
    subnet_id                    = azurerm_subnet.hub["dns"].id
    private_ip_allocation_method = "Dynamic"
  }
}

resource "azurerm_public_ip" "bastion" {
  count = var.enable_bastion ? 1 : 0

  name                = "${local.prefix}-pip-bastion"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  sku                 = "Standard"
  allocation_method   = "Static"
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_bastion_host" "hub" {
  count = var.enable_bastion ? 1 : 0

  name                = "${local.prefix}-bas-hub"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  sku                 = "Standard"
  tags                = azurerm_resource_group.shared.tags

  ip_configuration {
    name                 = "bastion"
    subnet_id            = azurerm_subnet.hub["bastion"].id
    public_ip_address_id = azurerm_public_ip.bastion[0].id
  }
}
