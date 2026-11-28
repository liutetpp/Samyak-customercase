terraform {
  required_version = ">= 1.10, < 2.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.57.0"
    }
  }
  backend "azurerm" {}
}

provider "azurerm" {
  resource_provider_registrations = "none"
  features {
    storage {
      # The private endpoint depends on the account; bootstrap through ARM.
      data_plane_available = false
    }
  }
  subscription_id = var.subscription_id
}

