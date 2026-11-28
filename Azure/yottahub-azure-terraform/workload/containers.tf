resource "azurerm_container_app_environment" "billing" {
  name                       = "cae-yotta-${local.env}-eus"
  resource_group_name        = azurerm_resource_group.workload.name
  location                   = azurerm_resource_group.workload.location
  infrastructure_subnet_id   = azurerm_subnet.app.id
  log_analytics_workspace_id = data.azurerm_log_analytics_workspace.shared.id
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
  dynamic "workload_profile" {
    for_each = local.prod ? { portal-d8 = 2, jobs-d8 = 0 } : {}
    content {
      name                  = workload_profile.key
      workload_profile_type = "D8"
      minimum_count         = workload_profile.value
      maximum_count         = 2
    }
  }
  tags = local.tags
}

locals {
  app_env = {
    BILLING_ENVIRONMENT = local.env
    PGHOST              = azurerm_postgresql_flexible_server.billing.fqdn
    PGDATABASE          = azurerm_postgresql_flexible_server_database.billing.name
    PGSSLMODE           = "verify-full"
    BILLING_BLOB_URL    = "${azurerm_storage_account.billing.primary_blob_endpoint}raw-bills"
    KEY_VAULT_URI       = azurerm_key_vault.workload.vault_uri
  }
}

resource "azurerm_container_app" "portal" {
  count                        = var.images == null ? 0 : 1
  name                         = "ca-yotta-portal-${local.env}"
  resource_group_name          = azurerm_resource_group.workload.name
  container_app_environment_id = azurerm_container_app_environment.billing.id
  revision_mode                = "Multiple"
  workload_profile_name        = local.prod ? "portal-d8" : "Consumption"
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app["portal"].id]
  }
  registry {
    server   = data.azurerm_container_registry.shared.login_server
    identity = azurerm_user_assigned_identity.app["portal"].id
  }
  ingress {
    external_enabled           = true
    allow_insecure_connections = false
    target_port                = 8080
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }
  template {
    min_replicas = local.prod ? 2 : 1
    max_replicas = local.prod ? 8 : 3
    container {
      name   = "portal"
      image  = "${data.azurerm_container_registry.shared.login_server}/${var.images.portal}"
      cpu    = 1
      memory = "2Gi"
      dynamic "env" {
        for_each = merge(local.app_env, local.portal_ai_env, {
          AZURE_CLIENT_ID = azurerm_user_assigned_identity.app["portal"].client_id
          PGUSER          = azurerm_user_assigned_identity.app["portal"].name
          ENTRA_TENANT_ID = data.azurerm_client_config.current.tenant_id
          ENTRA_AUDIENCE  = var.portal_audience
        })
        content {
          name  = env.key
          value = env.value
        }
      }
      liveness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/healthz"
      }
      readiness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/ready"
      }
    }
  }
  depends_on = [azurerm_role_assignment.pull]
  # After bootstrap the release pipeline owns the image and traffic weights.
  lifecycle {
    precondition {
      condition     = length(trimspace(var.portal_audience)) > 0
      error_message = "Set portal_audience to the audience enforced by the production or development portal image."
    }
    ignore_changes = [template[0].container[0].image, ingress[0].traffic_weight]
  }
  tags = local.tags
}

resource "azurerm_container_app_job" "billing" {
  count                        = var.images == null ? 0 : 1
  name                         = "caj-yotta-billing-${local.env}"
  resource_group_name          = azurerm_resource_group.workload.name
  location                     = azurerm_resource_group.workload.location
  container_app_environment_id = azurerm_container_app_environment.billing.id
  workload_profile_name        = local.prod ? "jobs-d8" : "Consumption"
  replica_timeout_in_seconds   = 3600
  replica_retry_limit          = 2
  dynamic "manual_trigger_config" {
    for_each = var.enable_schedule ? [] : [1]
    content {
      parallelism              = 1
      replica_completion_count = 1
    }
  }
  dynamic "schedule_trigger_config" {
    for_each = var.enable_schedule ? [1] : []
    content {
      cron_expression          = var.job_cron_utc
      parallelism              = 1
      replica_completion_count = 1
    }
  }
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app["job"].id]
  }
  registry {
    server   = data.azurerm_container_registry.shared.login_server
    identity = azurerm_user_assigned_identity.app["job"].id
  }
  template {
    container {
      name   = "billing-job"
      image  = "${data.azurerm_container_registry.shared.login_server}/${var.images.job}"
      cpu    = local.prod ? 2 : 1
      memory = local.prod ? "4Gi" : "2Gi"
      dynamic "env" {
        for_each = merge(local.app_env, {
          AZURE_CLIENT_ID = azurerm_user_assigned_identity.app["job"].client_id
          PGUSER          = azurerm_user_assigned_identity.app["job"].name
        })
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }
  depends_on = [azurerm_role_assignment.pull, azurerm_role_assignment.job_blob]
  tags       = local.tags
}
