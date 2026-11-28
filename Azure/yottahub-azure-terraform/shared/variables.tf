variable "subscription_id" {
  description = "Target Azure subscription UUID."
  type        = string
}
variable "registry_name" {
  description = "Globally unique ACR name shared by development and production."
  type        = string
  default     = "acryottabillingeus01"
}
variable "operations_email" {
  description = "Mailbox for the Azure Monitor action group."
  type        = string
  sensitive   = true
}
