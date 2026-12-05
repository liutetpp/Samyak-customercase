# HIN Tech Crosswise AI Landing Zone

Landing Zone 在现有 Azure 订阅内创建共享、生产和测试资源。先部署本目录，再使用 `aks_inputs` 为两个 AKS 环境生成参数。Landing Zone、生产 AKS 和测试 AKS 各用一个状态文件。

| 范围 | Terraform 配置 |
| --- | --- |
| 共享网络 | Hub VNet、双向 Spoke 对等互连、Azure Firewall Standard、节点及 Functions 出站路由、专用子网与 NSG、DNS Private Resolver 入站终结点、可选 Bastion |
| 环境与入口 | 生产及测试资源组和 Spoke，生产 APIM Standard v2、测试 APIM Developer，按证书配置启用生产 Application Gateway WAF v2 |
| 应用与数据 | 共享 Premium ACR、每环境 Hot LRS Blob、Key Vault、Cosmos DB for NoSQL、Azure AI Search S1，按运行时配置部署 Flex Consumption Function App |
| 平台私有访问 | ACR、Blob、Cosmos DB、Key Vault、Azure OpenAI、生产 APIM 以及已启用的 Search、Functions 和备份存储的 Private Endpoint 和 Private DNS |
| AI 服务 | 生产与测试各自的 East US Azure OpenAI 账户，按已核实的目录信息创建 Global Standard 模型部署 |
| 监控和治理 | Log Analytics、Application Insights、诊断归档、运维通知、可选的资源组 RBAC、Azure Policy、Defender for Containers、费用预算与 Entra 审核日志导出 |
| 备份 | Cosmos DB 生产单写区域、7 天连续备份，测试 Serverless、周期备份。按环境选择 AKS Backup Vault、每日备份计划、30 天操作层保留及相应存储，AKS 状态管理扩展、受信任访问和备份实例。 |

业务基础资源位于 Southeast Asia（`southeastasia`）。Azure OpenAI 账户位于 East US（`eastus`），Private Endpoint 位于相应的 Southeast Asia Spoke。Global Standard 的处理地域以该部署类型的服务规则为准。ACR 异地复制配置为 0 个区域。AKS 多可用区方案覆盖同一 Region 内的节点池。

## 准备参数

- 将 `landing-zone.tfvars.example` 复制为 `landing-zone.tfvars`，填写唯一的名称后缀、资源负责人和 APIM 发布者邮箱。
- 核对 Hub 和生产、测试 Spoke 的地址与现有 VNet、对等网络及本地 IDC 的路由。生产保留规划的 10.240.40.0/22 节点网段和 10.240.46.0/24 内部负载均衡器网段。测试 Spoke 和专用子网的示例地址需经网络负责人确认。DNS Resolver 提供入站解析地址，本地 DNS 条件转发和现有 IDC 连接由网络负责人配置。
- 在实施订阅校验区域、SKU 和配额。Azure Firewall、DNS Private Resolver、按需启用的 Bastion 与备份、Search S1 及按服务隔离配置的终结点应计入实际费用计划。生产 Cosmos DB 的 4,000 RU/s 配置为 SQL 数据库层的共享自动缩放上限。Search 生产 2 个副本，测试 1 个副本，各 1 个分区。
- 确认执行身份可管理目标资源和已选择的角色、策略、订阅计划及预算。按启用的功能注册资源提供程序。基础配置使用 `Microsoft.Network`、`Microsoft.ApiManagement`、`Microsoft.ContainerRegistry`、`Microsoft.DocumentDB`、`Microsoft.Storage`、`Microsoft.KeyVault`、`Microsoft.CognitiveServices`、`Microsoft.Search`、`Microsoft.Insights`、`Microsoft.OperationalInsights`。Functions 还使用 `Microsoft.Web` 和 `Microsoft.App`，AKS 备份还使用 `Microsoft.DataProtection` 和 `Microsoft.KubernetesConfiguration`。
- 使用预先创建的 Azure Blob 状态容器，并授权执行身份 `Storage Blob Data Contributor`。已有资源应先确定 Terraform 归属、按需导入并确认执行计划中的替换项。

## 部署 Landing Zone

从本目录运行并填写环境值。

```bash
cp -n landing-zone.tfvars.example landing-zone.tfvars
# 编辑 landing-zone.tfvars，填写已确认的环境参数。

az login
export ARM_SUBSCRIPTION_ID="填写目标订阅 ID"
az account set --subscription "$ARM_SUBSCRIPTION_ID"
export TF_DATA_DIR="$PWD/.terraform-lz"

terraform init -reconfigure \
  -backend-config="storage_account_name=填写状态存储账户名" \
  -backend-config="container_name=填写状态容器名" \
  -backend-config="key=hin-tech/landing-zone.tfstate"

terraform validate
terraform plan -input=false -var-file=landing-zone.tfvars -out=landing-zone.tfplan
terraform show landing-zone.tfplan
terraform apply landing-zone.tfplan
```

首次部署使用 `apim_private_only = false`。生产 APIM 私有终结点获批并验证后，将其设为 `true`，重新生成并评审计划，再应用变更。生产入口使用已批准的域名及可从 Hub 访问的 Key Vault 无版本证书 Secret URI。填入 `application_gateway` 后再次生成执行计划。Azure DNS 或现有域名服务负责把获批域名指向 `application_gateway_public_ip`。

在 `openai_models` 中填写 East US 可用的 GPT-6 Sol（short context）实际目录名称、版本、容量和部署名。按环境填写 Functions 运行时和实例上限。应用发布、APIM API 定义、AKS 内部 Ingress 清单、Search 索引以及应用托管身份的数据访问权限由各自发布流程配置。生产 Ingress 应在内部负载均衡器上监听 HTTPS，并按 APIM 接入网段限制来源。获批的 Entra 条件访问、MFA 和自助密码重置由租户管理员配置。

## 将平台资源接给 AKS

在已初始化的 Landing Zone 目录运行。每个环境分别导出一次。该命令需要 `jq`。

```bash
aks_env=dev
terraform output -json aks_inputs |
  jq -e --arg env "$aks_env" '.[$env]' > "../Terraform-AKS/$aks_env.landing-zone.tfvars.json"
```

进入 `Terraform-AKS`，填写相应环境的 Microsoft Entra 管理组及 Kubernetes 版本。按 AKS 部署说明初始化该环境的状态，再用两个参数文件生成执行计划。

```bash
terraform plan -input=false \
  -var-file="$aks_env.tfvars" \
  -var-file="$aks_env.landing-zone.tfvars.json" \
  -out="$aks_env.tfplan"
```

待 AKS 内部 Ingress 域名可从 APIM 解析并通过 TLS 验证，将对应 URL 填入 `apim_backend_urls`，再更新 Landing Zone。启用监控后检查 Container Insights、控制面日志、诊断归档和告警通知。启用备份后检查备份扩展及角色分配状态，并验证备份和还原。为应用和模型服务启用的数据面日志应按业务要求审查采集字段及保留设置。
