variable "subscription_id" {
  type        = string
  description = "Target Azure subscription UUID."
}
variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}
variable "registry_name" {
  type    = string
  default = "acryottabillingeus01"
}
variable "global_name_suffix" {
  description = "Optional suffix for globally unique workload resource names."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^[a-z0-9]{0,4}$", var.global_name_suffix))
    error_message = "Use up to four lowercase letters or digits."
  }
}
variable "postgres_admin" {
  description = "Existing Microsoft Entra group for database administration."
  type        = object({ object_id = string, group_name = string })
}
variable "images" {
  description = "ACR repository@sha256 references without the registry host. Null bootstraps infrastructure only."
  type        = object({ portal = string, job = string })
  default     = null
  validation {
    condition     = var.images == null ? true : alltrue([for v in [var.images.portal, var.images.job] : can(regex("^[a-z0-9._/-]+@sha256:[a-f0-9]{64}$", v))])
    error_message = "Use immutable repository@sha256 digests for both workloads."
  }
}
variable "job_cron_utc" {
  type        = string
  description = "Five-field cron expression in UTC."
}
variable "model" {
  description = "Verified production deployment type, model version and capacity. Capacity is in model-specific quota units."
  type        = object({ version = string, sku = string, capacity = number })
  default     = null
  validation {
    condition     = var.model == null ? true : (var.model.capacity >= 1 && floor(var.model.capacity) == var.model.capacity && var.model.sku == "Standard" && length(trimspace(var.model.version)) > 0 && !startswith(var.model.version, "REPLACE_"))
    error_message = "The East US baseline requires a version, Regional Standard (Standard), and whole positive capacity."
  }
}
variable "postgres_zone" {
  description = "Primary availability zone supported for the selected PostgreSQL SKU."
  type        = string
  default     = "1"
}
variable "postgres_standby_zone" {
  type    = string
  default = "2"
}

variable "enable_schedule" {
  description = "Enable recurring billing imports after the AWS writer is stopped."
  type        = bool
  default     = false
}
variable "portal_audience" {
  description = "Audience validated by the portal API when authenticating user tokens."
  type        = string
  default     = ""
}
variable "policy_initiative_id" {
  description = "Optional existing landing-zone policy set definition ID for the environment."
  type        = string
  default     = null
}
variable "policy_parameters" {
  description = "Policy assignment parameters as Azure parameter JSON, or null for initiative defaults."
  type        = string
  default     = null
}
