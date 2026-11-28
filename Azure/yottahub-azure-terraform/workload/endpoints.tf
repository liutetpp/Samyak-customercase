variable "private_link_members" {
  description = "Azure Private Link requiredMembers names; check the target service metadata if deploying into another cloud."
  type        = object({ blob = string, oai = string, search = string })
  default     = { blob = "blob", oai = "default", search = "searchService" }
}

locals {
  endpoints = merge({
    blob = {
      resource_id = azurerm_storage_account.billing.id
      subresource = "blob"
      ip          = "${local.prefix}.3.4"
      zones       = ["blob"]
    }
    }, local.prod ? {
    oai = {
      resource_id = azurerm_cognitive_account.ai[0].id
      subresource = "account"
      ip          = "${local.prefix}.3.5"
      zones       = ["openai", "cognitive", "foundry"]
    }
    search = {
      resource_id = azurerm_search_service.rules[0].id
      subresource = "searchService"
      ip          = "${local.prefix}.3.6"
      zones       = ["search"]
    }
  } : {})
}
resource "azurerm_private_endpoint" "service" {
  for_each            = local.endpoints
  name                = "pe-${each.key}-${local.env}"
  resource_group_name = azurerm_resource_group.workload.name
  location            = azurerm_resource_group.workload.location
  subnet_id           = azurerm_subnet.pe.id
  private_service_connection {
    name                           = "psc-${each.key}-${local.env}"
    private_connection_resource_id = each.value.resource_id
    is_manual_connection           = false
    subresource_names              = [each.value.subresource]
  }
  ip_configuration {
    name               = "ip-${each.key}"
    private_ip_address = each.value.ip
    subresource_name   = each.value.subresource
    member_name        = var.private_link_members[each.key]
  }
  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [for key in each.value.zones : azurerm_private_dns_zone.zone[key].id]
  }
  tags = local.tags
}
