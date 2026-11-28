resource "azurerm_resource_group_policy_assignment" "baseline" {
  count                = var.policy_initiative_id == null ? 0 : 1
  name                 = "pa-yotta-baseline-${local.env}"
  resource_group_id    = azurerm_resource_group.workload.id
  policy_definition_id = var.policy_initiative_id
  parameters           = var.policy_parameters
  description          = "YOTTAHUB billing landing-zone controls for ${local.env}."
}
