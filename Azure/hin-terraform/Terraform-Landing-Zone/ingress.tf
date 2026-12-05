resource "azurerm_api_management" "workload" {
  for_each = local.spokes

  name                          = "hin-${var.name_suffix}-apim-${each.value}"
  location                      = local.location
  resource_group_name           = azurerm_resource_group.workload[each.key].name
  publisher_name                = "HIN Tech"
  publisher_email               = var.apim_publisher_email
  sku_name                      = each.key == "prod" ? "StandardV2_1" : "Developer_1"
  virtual_network_type          = each.key == "prod" ? "External" : "Internal"
  public_network_access_enabled = each.key == "prod" ? !var.apim_private_only : true
  tags                          = azurerm_resource_group.workload[each.key].tags

  virtual_network_configuration {
    subnet_id = azurerm_subnet.spoke["${each.key}/snet-apim"].id
  }

  identity {
    type = "SystemAssigned"
  }

  depends_on = [
    azurerm_subnet_network_security_group_association.workload,
    azurerm_network_security_rule.apim_control_plane,
    azurerm_network_security_rule.apim_health_probe,
  ]
}

resource "azurerm_private_dns_zone" "apim_dev" {
  name                = "${azurerm_api_management.workload["dev"].name}.azure-api.net"
  resource_group_name = azurerm_resource_group.workload["dev"].name
  tags                = azurerm_resource_group.workload["dev"].tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "apim_dev" {
  name                  = "apim-to-dev"
  resource_group_name   = azurerm_resource_group.workload["dev"].name
  private_dns_zone_name = azurerm_private_dns_zone.apim_dev.name
  virtual_network_id    = azurerm_virtual_network.spoke["dev"].id
  registration_enabled  = false
}

resource "azurerm_private_dns_a_record" "apim_dev" {
  name                = "@"
  resource_group_name = azurerm_resource_group.workload["dev"].name
  zone_name           = azurerm_private_dns_zone.apim_dev.name
  ttl                 = 300
  records             = azurerm_api_management.workload["dev"].private_ip_addresses
}

resource "azurerm_api_management_backend" "aks" {
  for_each = var.apim_backend_urls

  name                = "crosswise-aks"
  api_management_name = azurerm_api_management.workload[each.key].name
  resource_group_name = azurerm_resource_group.workload[each.key].name
  protocol            = "http"
  url                 = each.value

  tls {
    validate_certificate_chain = true
    validate_certificate_name  = true
  }

  lifecycle {
    precondition {
      condition     = each.key == "dev" || var.apim_private_only
      error_message = "先关闭生产 APIM 公网访问，再配置生产 AKS 后端。"
    }
  }
}

resource "azurerm_user_assigned_identity" "appgw" {
  count = var.application_gateway == null ? 0 : 1

  name                = "${local.prefix}-id-appgw"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_role_assignment" "appgw_certificate" {
  count = var.application_gateway == null ? 0 : 1

  scope                = var.application_gateway.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.appgw[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_public_ip" "appgw" {
  count = var.application_gateway == null ? 0 : 1

  name                = "${local.prefix}-pip-appgw"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  sku                 = "Standard"
  allocation_method   = "Static"
  tags                = azurerm_resource_group.shared.tags
}

resource "azurerm_web_application_firewall_policy" "appgw" {
  count = var.application_gateway == null ? 0 : 1

  name                = "${local.prefix}-waf-prd"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  tags                = azurerm_resource_group.workload["prod"].tags

  policy_settings {
    mode    = "Prevention"
    enabled = true
  }

  managed_rules {
    managed_rule_set {
      type    = "OWASP"
      version = "3.2"
    }
  }
}

resource "azurerm_application_gateway" "prod" {
  count = var.application_gateway == null ? 0 : 1

  name                = "${local.prefix}-agw-prd"
  resource_group_name = azurerm_resource_group.shared.name
  location            = local.location
  firewall_policy_id  = azurerm_web_application_firewall_policy.appgw[0].id
  tags                = azurerm_resource_group.workload["prod"].tags

  sku {
    name = "WAF_v2"
    tier = "WAF_v2"
  }

  autoscale_configuration {
    min_capacity = var.application_gateway.min_capacity
    max_capacity = var.application_gateway.max_capacity
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.appgw[0].id]
  }

  ssl_certificate {
    name                = "https"
    key_vault_secret_id = var.application_gateway.certificate_secret_id
  }

  ssl_policy {
    policy_type = "Predefined"
    policy_name = "AppGwSslPolicy20220101S"
  }

  gateway_ip_configuration {
    name      = "hub-ingress"
    subnet_id = azurerm_subnet.hub["ingress"].id
  }

  frontend_ip_configuration {
    name                 = "public"
    public_ip_address_id = azurerm_public_ip.appgw[0].id
  }

  frontend_port {
    name = "https"
    port = 443
  }

  backend_address_pool {
    name  = "apim"
    fqdns = ["${azurerm_api_management.workload["prod"].name}.azure-api.net"]
  }

  backend_http_settings {
    name                                = "apim-https"
    cookie_based_affinity               = "Disabled"
    port                                = 443
    protocol                            = "Https"
    request_timeout                     = 60
    pick_host_name_from_backend_address = true
    probe_name                          = "apim"
  }

  probe {
    name                                      = "apim"
    protocol                                  = "Https"
    path                                      = "/status-0123456789abcdef"
    interval                                  = 30
    timeout                                   = 10
    unhealthy_threshold                       = 3
    pick_host_name_from_backend_http_settings = true
  }

  http_listener {
    name                           = "https"
    frontend_ip_configuration_name = "public"
    frontend_port_name             = "https"
    protocol                       = "Https"
    host_name                      = var.application_gateway.host_name
    ssl_certificate_name           = "https"
    require_sni                    = true
  }

  request_routing_rule {
    name                       = "apim"
    rule_type                  = "Basic"
    priority                   = 100
    http_listener_name         = "https"
    backend_address_pool_name  = "apim"
    backend_http_settings_name = "apim-https"
  }

  lifecycle {
    precondition {
      condition     = var.apim_private_only
      error_message = "请先确认生产 APIM 私有端点已批准，再关闭公网访问并启用 Application Gateway。"
    }
  }

  depends_on = [
    azurerm_private_endpoint.service,
    azurerm_private_dns_zone_virtual_network_link.service,
    azurerm_virtual_network_peering.spoke_to_hub,
    azurerm_role_assignment.appgw_certificate,
    azurerm_subnet_network_security_group_association.ingress,
  ]
}
