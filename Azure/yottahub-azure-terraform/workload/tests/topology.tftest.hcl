mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = { tenant_id = "00000000-0000-4000-a000-000000000003" }
  }
  mock_data "azurerm_container_registry" {
    defaults = { id = "/subscriptions/00000000-0000-4000-a000-000000000001/resourceGroups/mock-shared/providers/Microsoft.ContainerRegistry/registries/mockregistry", login_server = "mockregistry.azurecr.io" }
  }
  mock_data "azurerm_log_analytics_workspace" {
    defaults = { id = "/subscriptions/00000000-0000-4000-a000-000000000001/resourceGroups/mock-shared/providers/Microsoft.OperationalInsights/workspaces/mock-workspace" }
  }
  mock_data "azurerm_monitor_action_group" {
    defaults = { id = "/subscriptions/00000000-0000-4000-a000-000000000001/resourceGroups/mock-shared/providers/Microsoft.Insights/actionGroups/mock-ops" }
  }
}

variables {
  subscription_id = "00000000-0000-4000-a000-000000000001"
  postgres_admin = {
    object_id  = "00000000-0000-4000-a000-000000000002"
    group_name = "fixture-postgres-admins"
  }
  portal_audience = "api://fixture-billing"
  job_cron_utc    = "0 2 * * *"
}

run "development_bootstrap" {
  command = plan
  variables { environment = "dev" }
  assert {
    condition     = output.private_endpoints == { blob = "10.43.3.4" } && length(azurerm_container_app.portal) == 0 && length(azurerm_cognitive_account.ai) == 0
    error_message = "Dev bootstrap must only allocate its Blob endpoint and must not create AI or empty workloads."
  }
}
run "production_release" {
  command = plan
  variables {
    environment = "prod"
    model       = { version = "2025-08-07", sku = "Standard", capacity = 1 }
    images = {
      portal = "billing/portal@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      job    = "billing/job@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    }
  }
  assert {
    condition     = output.private_endpoints == { blob = "10.42.3.4", oai = "10.42.3.5", search = "10.42.3.6" } && azurerm_container_app.portal[0].workload_profile_name == "portal-d8" && azurerm_container_app_job.billing[0].workload_profile_name == "jobs-d8"
    error_message = "Production must keep three fixed endpoint addresses and separate portal and batch pools."
  }
}

run "dev_scheduled_release" {
  command = plan
  variables {
    environment     = "dev"
    enable_schedule = true
    images = {
      portal = "billing/portal@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      job    = "billing/job@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    }
  }
  assert {
    condition     = length(azurerm_container_app_job.billing[0].schedule_trigger_config) == 1 && length(azurerm_container_app_job.billing[0].manual_trigger_config) == 0 && azurerm_container_app.portal[0].template[0].max_replicas == 3
    error_message = "Scheduled development release must enable just the timer and keep the three-replica cap."
  }
}
run "reject_prod_without_model" {
  command = plan
  variables { environment = "prod" }
  expect_failures = [azurerm_resource_group.workload]
}
