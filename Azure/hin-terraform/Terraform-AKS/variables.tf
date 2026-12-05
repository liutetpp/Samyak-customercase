variable "environment" {
  description = "部署环境。prod 为生产，dev 为测试。"
  type        = string
  nullable    = false

  validation {
    condition     = contains(["prod", "dev"], var.environment)
    error_message = "environment 必须是 prod 或 dev。"
  }
}

variable "name_prefix" {
  description = "AKS 和托管标识名称前缀。"
  type        = string
  default     = "hin-crosswise"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,28}[a-z0-9]$", var.name_prefix))
    error_message = "name_prefix 须为 2 至 30 位小写字母、数字或连字符，以字母开头，并以字母或数字结尾。"
  }
}

variable "aks_resource_group_name" {
  description = "部署 AKS 和控制平面托管标识的现有资源组。"
  type        = string
  nullable    = false
}

variable "network" {
  description = "当前环境在 Southeast Asia 的现有 VNet、AKS 节点子网及内部负载均衡器子网。"
  type = object({
    resource_group_name     = string
    vnet_name               = string
    node_subnet_name        = string
    internal_lb_subnet_name = string
  })
  nullable = false

  validation {
    condition     = lower(var.network.node_subnet_name) != lower(var.network.internal_lb_subnet_name)
    error_message = "AKS 节点子网与内部负载均衡器子网必须不同。"
  }
}

variable "acr_id" {
  description = "允许 AKS 拉取镜像的项目共享 ACR 资源 ID。注册表权限模式使用 RBAC Registry Permissions。"
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^/subscriptions/[^/]+/resourcegroups/[^/]+/providers/microsoft\\.containerregistry/registries/[a-z0-9]+$", lower(var.acr_id)))
    error_message = "acr_id 必须是完整的 Azure Container Registry 资源 ID。"
  }
}

variable "aks_admin_group_object_ids" {
  description = "获准管理该环境 AKS 的 Microsoft Entra 安全组对象 ID。"
  type        = set(string)
  nullable    = false

  validation {
    condition = length(var.aks_admin_group_object_ids) > 0 && alltrue([
      for id in var.aks_admin_group_object_ids : can(regex("(?i)^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))
    ])
    error_message = "至少填写一个有效格式的 Microsoft Entra 组对象 ID。"
  }
}

variable "kubernetes_version" {
  description = "经 Southeast Asia 支持列表与实施审批确认的 Kubernetes 版本。"
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^1\\.[0-9]+\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version 必须包含主版本、次版本和补丁版本。"
  }
}

variable "outbound_type" {
  description = "AKS 出站方式。负载均衡器出站使用 loadBalancer，已有防火墙和默认路由时使用 userDefinedRouting。"
  type        = string
  default     = "loadBalancer"
  nullable    = false

  validation {
    condition     = contains(["loadBalancer", "userDefinedRouting"], var.outbound_type)
    error_message = "outbound_type 必须是 loadBalancer 或 userDefinedRouting。"
  }
}

variable "pod_cidr" {
  description = "Azure CNI Overlay Pod IPv4 网段。"
  type        = string
  default     = "172.16.0.0/20"
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.pod_cidr)) && try(tonumber(split("/", var.pod_cidr)[1]) <= 20, false)
    error_message = "pod_cidr 必须是 IPv4 CIDR，前缀长度最多为 20，为节点和升级留出 /24 地址块。"
  }
}

variable "service_cidr" {
  description = "Kubernetes Service IPv4 网段。集群 DNS 使用该网段的第 10 个主机地址。"
  type        = string
  default     = "192.168.8.0/22"
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.service_cidr)) && try(tonumber(split("/", var.service_cidr)[1]) > 12 && tonumber(split("/", var.service_cidr)[1]) <= 28, false)
    error_message = "service_cidr 必须是前缀长度为 13 至 28 的 IPv4 CIDR。"
  }
}

variable "landing_zone_monitor" {
  description = "Landing Zone 监控对象。由 aks_inputs 输出提供。"
  type = object({
    workspace_id       = string
    archive_storage_id = string
    action_group_id    = optional(string)
    defender_enabled   = optional(bool, false)
  })
  default = null
}

variable "landing_zone_backup" {
  description = "Landing Zone AKS 备份对象。由 aks_inputs 输出提供。"
  type = object({
    vault_id               = string
    vault_principal_id     = string
    policy_id              = string
    snapshot_group_id      = string
    snapshot_group_name    = string
    storage_id             = string
    storage_name           = string
    storage_group_name     = string
    storage_container_name = string
  })
  default = null
}
