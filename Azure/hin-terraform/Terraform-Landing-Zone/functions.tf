resource "azurerm_service_plan" "function" {
  for_each = var.functions

  name                = "${local.prefix}-asp-${local.spokes[each.key]}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = local.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_storage_container" "function_code" {
  for_each = var.functions

  name                  = "function-code"
  storage_account_id    = azurerm_storage_account.workload[each.key].id
  container_access_type = "private"
}

resource "azurerm_user_assigned_identity" "function" {
  for_each = var.functions

  name                = "${local.prefix}-id-func-${local.spokes[each.key]}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = local.location
  tags                = azurerm_resource_group.workload[each.key].tags
}

resource "azurerm_role_assignment" "function_storage" {
  for_each = var.functions

  scope                = azurerm_storage_account.workload[each.key].id
  role_definition_name = "Storage Blob Data Owner"
  principal_id         = azurerm_user_assigned_identity.function[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_function_app_flex_consumption" "workload" {
  for_each = var.functions

  name                                           = "hin-${var.name_suffix}-func-${local.spokes[each.key]}"
  resource_group_name                            = azurerm_resource_group.workload[each.key].name
  location                                       = local.location
  service_plan_id                                = azurerm_service_plan.function[each.key].id
  storage_container_type                         = "blobContainer"
  storage_container_endpoint                     = "${azurerm_storage_account.workload[each.key].primary_blob_endpoint}${azurerm_storage_container.function_code[each.key].name}"
  storage_authentication_type                    = "UserAssignedIdentity"
  storage_user_assigned_identity_id              = azurerm_user_assigned_identity.function[each.key].id
  runtime_name                                   = each.value.runtime_name
  runtime_version                                = each.value.runtime_version
  instance_memory_in_mb                          = 2048
  maximum_instance_count                         = each.value.maximum_instance_count
  virtual_network_subnet_id                      = azurerm_subnet.spoke["${each.key}/snet-functions"].id
  public_network_access_enabled                  = false
  https_only                                     = true
  webdeploy_publish_basic_authentication_enabled = false
  tags                                           = azurerm_resource_group.workload[each.key].tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.function[each.key].id]
  }

  app_settings = {
    AzureWebJobsStorage__accountName = azurerm_storage_account.workload[each.key].name
    AzureWebJobsStorage__credential  = "managedidentity"
    AzureWebJobsStorage__clientId    = azurerm_user_assigned_identity.function[each.key].client_id
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.workload[each.key].connection_string
  }

  depends_on = [
    azurerm_role_assignment.function_storage,
    azurerm_private_endpoint.service,
    azurerm_private_dns_zone_virtual_network_link.service,
    azurerm_subnet_network_security_group_association.workload,
    azurerm_subnet_route_table_association.function,
  ]
}
