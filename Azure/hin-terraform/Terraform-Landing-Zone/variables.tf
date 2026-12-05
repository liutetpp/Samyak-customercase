variable "name_suffix" {
  description = "全局资源名称唯一后缀。创建后保持一致。"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{4,10}$", var.name_suffix))
    error_message = "name_suffix 须为 4 至 10 位小写字母或数字。"
  }
}

variable "department" {
  type    = string
  default = "IT"
}

variable "resource_owner" {
  description = "资源负责人或负责团队。"
  type        = string
}

variable "hub_network" {
  description = "Hub VNet 和各专用子网 IPv4 CIDR。"
  type = object({
    address_space     = string
    ingress           = string
    firewall          = string
    dns               = string
    private_endpoints = string
    bastion           = string
  })
  default = {
    address_space     = "10.0.0.0/16"
    ingress           = "10.0.1.0/24"
    firewall          = "10.0.2.0/26"
    bastion           = "10.0.3.0/26"
    dns               = "10.0.4.0/28"
    private_endpoints = "10.0.5.0/24"
  }
}

variable "spoke_networks" {
  description = "生产与测试 Spoke 及专用子网 IPv4 CIDR。"
  type = map(object({
    address_spaces    = list(string)
    nodes             = string
    internal_lb       = string
    apim              = string
    private_endpoints = string
    functions         = string
  }))
  default = {
    prod = {
      address_spaces    = ["10.1.0.0/16", "10.240.40.0/21"]
      nodes             = "10.240.40.0/22"
      internal_lb       = "10.240.46.0/24"
      apim              = "10.1.1.0/24"
      private_endpoints = "10.1.2.0/24"
      functions         = "10.1.3.0/24"
    }
    dev = {
      address_spaces    = ["10.2.0.0/16"]
      nodes             = "10.2.1.0/24"
      internal_lb       = "10.2.2.0/24"
      apim              = "10.2.3.0/24"
      private_endpoints = "10.2.4.0/24"
      functions         = "10.2.5.0/24"
    }
  }

  validation {
    condition     = toset(keys(var.spoke_networks)) == toset(["prod", "dev"])
    error_message = "spoke_networks 必须分别包含 prod 与 dev。"
  }
}

variable "enable_bastion" {
  type    = bool
  default = false
}

variable "approved_egress_fqdns" {
  description = "客户批准由防火墙放行的应用 HTTPS 目标域名。"
  type        = list(string)
  default     = []
}

variable "apim_publisher_email" {
  description = "已批准的 API Management 发布者邮箱。"
  type        = string

  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+\\.[^@ ]+$", var.apim_publisher_email))
    error_message = "apim_publisher_email 必须是有效格式的邮箱。"
  }
}

variable "apim_private_only" {
  description = "生产 APIM 私有终结点已批准且验证后，设为 true 关闭公网访问。"
  type        = bool
  default     = false
}

variable "apim_backend_urls" {
  description = "按环境提供已部署的 AKS 内部 HTTPS Ingress URL。"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for env, url in var.apim_backend_urls : contains(["prod", "dev"], env) && startswith(url, "https://")
    ])
    error_message = "apim_backend_urls 仅接受 prod 或 dev 的 HTTPS URL。"
  }
}

variable "application_gateway" {
  description = "可选的生产 HTTPS 入口。使用可从 Hub 访问的 Key Vault 无版本 PFX Secret URI。"
  type = object({
    host_name             = string
    key_vault_id          = string
    certificate_secret_id = string
    min_capacity          = optional(number, 2)
    max_capacity          = optional(number, 10)
  })
  default = null
}

variable "enable_search" {
  description = "启用 Southeast Asia 的 Azure AI Search S1。"
  type        = bool
  default     = true
}

variable "functions" {
  description = "按环境部署 Flex Consumption Function App，按应用填写运行时与扩容上限。"
  type = map(object({
    runtime_name           = string
    runtime_version        = string
    maximum_instance_count = optional(number, 40)
  }))
  default = {}

  validation {
    condition     = alltrue([for env in keys(var.functions) : contains(["prod", "dev"], env)])
    error_message = "functions 只支持 prod 和 dev。"
  }
}

variable "openai_models" {
  description = "按环境填写获批的 East US Global Standard 模型目录名称、版本和部署容量。"
  type = map(object({
    deployment_name = string
    catalog_name    = string
    catalog_version = string
    capacity        = number
    rai_policy_name = optional(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for env, model in var.openai_models : contains(["prod", "dev"], env) && model.capacity > 0 && floor(model.capacity) == model.capacity])
    error_message = "openai_models 只支持 prod 和 dev，且部署容量必须是正整数。"
  }
}

variable "notification_emails" {
  description = "获批准的运维告警邮件地址。"
  type        = list(string)
  default     = []
}

variable "model_budgets" {
  description = "模型资源组月预算。金额按订阅的账单币种填写，起始日使用 YYYY-MM-01T00:00:00Z。"
  type = map(object({
    amount     = number
    start_date = string
  }))
  default = {}

  validation {
    condition     = alltrue([for env, budget in var.model_budgets : contains(["prod", "dev"], env) && budget.amount > 0])
    error_message = "model_budgets 只支持 prod 和 dev，且预算必须大于零。"
  }
}

variable "project_monthly_budget" {
  description = "按 Project 标签筛选的月度预算，金额按账单币种填写。"
  type = object({
    amount     = number
    start_date = string
  })
  default = null

  validation {
    condition     = try(var.project_monthly_budget.amount, 1) > 0
    error_message = "项目月度预算必须大于零。"
  }
}

variable "policy_initiative_id" {
  description = "已批准用于评估本项目资源组的 Azure Policy initiative 资源 ID。"
  type        = string
  default     = null
}

variable "policy_parameters_json" {
  description = "所选 initiative 的已批准 JSON 参数。"
  type        = string
  default     = null
}

variable "enable_defender_for_containers" {
  description = "在当前订阅启用 Defender for Containers 付费计划。"
  type        = bool
  default     = false
}

variable "resource_group_roles" {
  description = "按获批 Entra 安全组为项目资源组分配内置角色。"
  type = map(object({
    target_group = string
    principal_id = string
    role         = string
  }))
  default = {}

  validation {
    condition = alltrue([
      for entry in var.resource_group_roles :
      contains(["shared", "prod", "dev", "model-prod", "model-dev"], entry.target_group) &&
      contains(["Owner", "Contributor", "Reader", "Network Contributor", "Monitoring Reader", "Log Analytics Reader"], entry.role)
    ])
    error_message = "resource_group_roles 的资源组和内置角色须在项目支持的范围内。"
  }
}

variable "entra_audit_event_hub" {
  description = "可选的租户审核和登录日志目标。使用已批准的 Event Hub 与命名空间授权规则。"
  type = object({
    name                  = string
    authorization_rule_id = string
  })
  default = null
}

variable "aks_backup" {
  description = "按环境配置 AKS 每日备份计划，start_time 使用 UTC ISO 8601 时间。"
  type = map(object({
    start_time = string
  }))
  default = {}

  validation {
    condition     = alltrue([for env in keys(var.aks_backup) : contains(["prod", "dev"], env)])
    error_message = "aks_backup 只支持 prod 和 dev。"
  }
}
