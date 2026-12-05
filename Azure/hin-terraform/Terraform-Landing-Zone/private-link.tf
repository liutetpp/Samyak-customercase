locals {
  private_dns_zones = merge(
    {
      blob   = "privatelink.blob.core.windows.net"
      cosmos = "privatelink.documents.azure.com"
      vault  = "privatelink.vaultcore.azure.net"
      acr    = "privatelink.azurecr.io"
      openai = "privatelink.openai.azure.com"
      apim   = "privatelink.azure-api.net"
    },
    var.enable_search ? { search = "privatelink.search.windows.net" } : {},
    length(var.functions) > 0 ? { function = "privatelink.azurewebsites.net" } : {},
  )

  private_dns_links = merge([
    for service in keys(local.private_dns_zones) : {
      for network in ["hub", "prod", "dev"] : "${service}/${network}" => {
        service = service
        network = network
      }
    }
  ]...)

  service_endpoints = merge(
    {
      acr = {
        service  = "acr"
        env      = "shared"
        target   = azurerm_container_registry.shared.id
        subgroup = "registry"
      }
      "prod/apim" = {
        service  = "apim"
        env      = "prod"
        target   = azurerm_api_management.workload["prod"].id
        subgroup = "Gateway"
      }
    },
    merge([
      for env in keys(local.spokes) : {
        "${env}/blob" = {
          service  = "blob"
          env      = env
          target   = azurerm_storage_account.workload[env].id
          subgroup = "blob"
        }
        "${env}/cosmos" = {
          service  = "cosmos"
          env      = env
          target   = azurerm_cosmosdb_account.workload[env].id
          subgroup = "Sql"
        }
        "${env}/vault" = {
          service  = "vault"
          env      = env
          target   = azurerm_key_vault.workload[env].id
          subgroup = "vault"
        }
        "${env}/openai" = {
          service  = "openai"
          env      = env
          target   = azurerm_cognitive_account.openai[env].id
          subgroup = "account"
        }
      }
    ]...),
    {
      for env in keys(azurerm_search_service.workload) : "${env}/search" => {
        service  = "search"
        env      = env
        target   = azurerm_search_service.workload[env].id
        subgroup = "searchService"
      }
    },
    {
      for env in keys(var.aks_backup) : "${env}/backup" => {
        service  = "blob"
        env      = env
        target   = azurerm_storage_account.aks_backup[env].id
        subgroup = "blob"
      }
    },
  )
}

resource "azurerm_private_dns_zone" "service" {
  for_each = local.private_dns_zones

  name                = each.value
  resource_group_name = azurerm_resource_group.shared.name
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "service" {
  for_each = local.private_dns_links

  name                  = "${each.value.service}-${each.value.network}"
  resource_group_name   = azurerm_resource_group.shared.name
  private_dns_zone_name = azurerm_private_dns_zone.service[each.value.service].name
  virtual_network_id    = each.value.network == "hub" ? azurerm_virtual_network.hub.id : azurerm_virtual_network.spoke[each.value.network].id
  registration_enabled  = false
  tags                  = azurerm_resource_group.shared.tags
}

resource "azurerm_private_endpoint" "service" {
  for_each = local.service_endpoints

  name                = "pe-${replace(each.key, "/", "-")}"
  location            = local.location
  resource_group_name = each.value.env == "shared" ? azurerm_resource_group.shared.name : azurerm_resource_group.workload[each.value.env].name
  subnet_id           = each.value.env == "shared" ? azurerm_subnet.hub["shared"].id : azurerm_subnet.spoke["${each.value.env}/snet-private-data"].id

  private_service_connection {
    name                           = "connection"
    private_connection_resource_id = each.value.target
    subresource_names              = [each.value.subgroup]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "azure-private-link"
    private_dns_zone_ids = [azurerm_private_dns_zone.service[each.value.service].id]
  }

  tags = merge(local.tags, { Environment = each.value.env })
}

resource "azurerm_private_endpoint" "function" {
  for_each = var.functions

  name                = "pe-${each.key}-functions"
  location            = local.location
  resource_group_name = azurerm_resource_group.workload[each.key].name
  subnet_id           = azurerm_subnet.spoke["${each.key}/snet-private-data"].id

  private_service_connection {
    name                           = "connection"
    private_connection_resource_id = azurerm_function_app_flex_consumption.workload[each.key].id
    subresource_names              = ["sites"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "azure-private-link"
    private_dns_zone_ids = [azurerm_private_dns_zone.service["function"].id]
  }

  tags = azurerm_resource_group.workload[each.key].tags
}
