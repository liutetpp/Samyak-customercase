# A Foundry account (AIServices) exposes the Azure OpenAI endpoint and hosts a
# project. This avoids an extra Azure OpenAI account and private endpoint.
resource "azurerm_cognitive_account" "ai" {
  count                         = local.prod ? 1 : 0
  name                          = "oai-yotta-prod-eus${local.suffix}"
  location                      = azurerm_resource_group.workload.location
  resource_group_name           = azurerm_resource_group.workload.name
  kind                          = "AIServices"
  sku_name                      = "S0"
  custom_subdomain_name         = "oai-yotta-prod-eus${local.suffix}"
  project_management_enabled    = true
  public_network_access_enabled = false
  local_auth_enabled            = false
  identity { type = "SystemAssigned" }
  tags = local.tags
}
resource "azurerm_cognitive_account_project" "billing" {
  count                = local.prod ? 1 : 0
  name                 = "fdy-yotta-prod-eus"
  display_name         = "YOTTAHUB Billing"
  location             = azurerm_resource_group.workload.location
  cognitive_account_id = azurerm_cognitive_account.ai[0].id
  identity { type = "SystemAssigned" }
  tags = local.tags
}
resource "azurerm_cognitive_deployment" "billing" {
  count                = local.prod && var.model != null ? 1 : 0
  name                 = "billing-gpt-5"
  cognitive_account_id = azurerm_cognitive_account.ai[0].id
  model {
    format  = "OpenAI"
    name    = "gpt-5-mini"
    version = var.model.version
  }
  sku {
    name     = var.model.sku
    capacity = var.model.capacity
  }
}
resource "azurerm_search_service" "rules" {
  count                         = local.prod ? 1 : 0
  name                          = "srch-yotta-prod-eus-01${local.suffix}"
  resource_group_name           = azurerm_resource_group.workload.name
  location                      = azurerm_resource_group.workload.location
  sku                           = "standard2"
  replica_count                 = 2
  partition_count               = 1
  local_authentication_enabled  = false
  public_network_access_enabled = false
  tags                          = local.tags
}
resource "azurerm_role_assignment" "project_user" {
  count                = local.prod ? 1 : 0
  scope                = azurerm_cognitive_account_project.billing[0].id
  role_definition_name = "Azure AI User"
  principal_id         = azurerm_user_assigned_identity.app["portal"].principal_id
  principal_type       = "ServicePrincipal"
}
resource "azurerm_role_assignment" "model_user" {
  count                = local.prod ? 1 : 0
  scope                = azurerm_cognitive_account.ai[0].id
  role_definition_name = "Cognitive Services OpenAI User"
  principal_id         = azurerm_user_assigned_identity.app["portal"].principal_id
  principal_type       = "ServicePrincipal"
}
resource "azurerm_role_assignment" "rules_reader" {
  count                = local.prod ? 1 : 0
  scope                = azurerm_search_service.rules[0].id
  role_definition_name = "Search Index Data Reader"
  principal_id         = azurerm_user_assigned_identity.app["portal"].principal_id
  principal_type       = "ServicePrincipal"
}
locals {
  portal_ai_env = local.prod ? {
    AZURE_OPENAI_ENDPOINT     = "https://${azurerm_cognitive_account.ai[0].custom_subdomain_name}.openai.azure.com/"
    AZURE_OPENAI_DEPLOYMENT   = try(azurerm_cognitive_deployment.billing[0].name, null)
    AZURE_AI_PROJECT_ENDPOINT = "https://${azurerm_cognitive_account.ai[0].custom_subdomain_name}.services.ai.azure.com/api/projects/${azurerm_cognitive_account_project.billing[0].name}"
    AZURE_SEARCH_ENDPOINT     = "https://${azurerm_search_service.rules[0].name}.search.windows.net"
  } : {}
}
