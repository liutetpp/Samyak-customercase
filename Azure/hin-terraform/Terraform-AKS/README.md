# HIN Tech Crosswise AI AKS

此配置按环境部署一个 Southeast Asia（`southeastasia`）Standard 私有 AKS 集群，为控制平面和 kubelet 分配独立的托管标识，并授予 kubelet 镜像拉取权限。它接入现有环境资源组、VNet、节点子网和内部负载均衡器子网，复用 Southeast Asia 的共享 Premium ACR。应用、Ingress 服务和 Azure OpenAI 由各自的部署流程管理。Azure OpenAI 的生产和测试规划为 East US（`eastus`）的 Global 部署，模型处理地域以部署类型的服务规则为准。

| 环境 | 系统池 | 应用池 | AI 编排池 | 合计 |
| --- | ---: | ---: | ---: | ---: |
| `prod` 生产 | 3 | 3 | 2 | 8 |
| `dev` 测试 | 2 | 1 | 1 | 4 |

各池使用 Linux `Standard_D4s_v5`、128 GiB 托管 OS 磁盘和可用区 1、2、3。部署前核实订阅配额、各区 SKU 供给和 E10 估算对应的实际磁盘 SKU。节点按表中数量配置，容量调整和测试环境计费时段由运维安排。工作负载可按 `workload=app` 或 `workload=ai` 调度。

## 部署前准备

使用本项目新建的 Landing Zone 时，先部署同级 `Terraform-Landing-Zone`。将其 `aks_inputs` 中对应环境的输出保存为 `<环境>.landing-zone.tfvars.json`，在 `terraform plan` 命令中把该文件作为第二个 `-var-file`。此文件提供环境资源组、VNet、ACR、Firewall 出站及监控参数，并可接入已启用的 AKS 备份。原参数文件中的 Microsoft Entra 管理组和 Kubernetes 版本仍需填写。

- 确认目标环境的 AKS 资源组和 VNet 已创建。使用 Azure CNI Overlay 和 Cilium，Pod 网段默认 `172.16.0.0/20`，Service 网段默认 `192.168.8.0/22`。核实这两个网段与 VNet、对等网络及其他互联网络之间的地址规划。
- 确认节点可以访问 AKS 和共享 ACR 所需的端点及 DNS。默认使用 Standard Load Balancer 出站。已有防火墙和默认路由的环境可在参数文件内设为 `outbound_type = "userDefinedRouting"`。
- 确认共享 ACR 使用 RBAC Registry Permissions 模式，并核实集群身份可在整个目标注册表拉取镜像。内部负载均衡器由工作负载部署创建，其 AKS Service 应指定 `internal_lb_subnet_name` 输出的子网。
- 确认执行身份具备在目标资源组内创建资源、读取现有网络资源，并在 VNet、kubelet 托管标识和 ACR 作用域创建角色分配的权限。目标订阅应已注册 `Microsoft.ContainerService`、`Microsoft.Compute`、`Microsoft.Network`、`Microsoft.ManagedIdentity` 和 `Microsoft.ContainerRegistry`。预先准备可从执行机访问的 Azure Blob 状态容器，并为执行身份授予该容器的 `Storage Blob Data Contributor`。
- 使用 `az aks get-versions --location southeastasia --output table` 核对可用的 Kubernetes 版本。

## 生成执行计划

在此目录运行。测试使用 `aks_env=dev`，生产使用 `aks_env=prod`。在同一个 shell 中执行对应环境的命令。

```bash
aks_env=dev
export TF_DATA_DIR="$PWD/.terraform-$aks_env"

cp -n "$aks_env.tfvars.example" "$aks_env.tfvars"
# 编辑参数文件，填写现有资源名称、ACR ID、Entra 组 ID 和 Kubernetes 完整版本。

az login
export ARM_SUBSCRIPTION_ID="填写目标订阅 ID"
az account set --subscription "$ARM_SUBSCRIPTION_ID"

terraform init -reconfigure \
  -backend-config="storage_account_name=填写状态存储账户名" \
  -backend-config="container_name=填写状态容器名" \
  -backend-config="key=hin-tech/aks/$aks_env.tfstate"

terraform validate
terraform plan -input=false -var-file="$aks_env.tfvars" -out="$aks_env.tfplan"
terraform show "$aks_env.tfplan"
```

确认计划中的环境、订阅、节点容量、角色分配以及资源变化后，应用已评审的计划。

```bash
terraform apply "$aks_env.tfplan"
```

从可以访问并解析 AKS 私有 API 的执行机获取用户凭据。运维身份需要读取集群用户凭据及相应的集群权限。

```bash
az aks get-credentials \
  --resource-group "$(terraform output -raw resource_group_name)" \
  --name "$(terraform output -raw aks_name)"
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -L agentpool,topology.kubernetes.io/zone
```
