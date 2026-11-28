# YOTTAHUB 多云账单平台 · Azure Terraform

本仓库配置 **East US** 的账单门户、定时导入作业、PostgreSQL、历史账单存储和 AI 费用分析基础设施。门户与查询 API 使用 Azure Container Apps，批处理使用 Container Apps Jobs。代码存放在 GitHub，可在本机或 Azure Pipelines 中使用同一份 Terraform 配置。

## 目录与状态

| 目录或文件 | 用途 |
| --- | --- |
| `shared/` | 共享 ACR、Log Analytics 及 Azure Monitor 通知组 |
| `workload/` | 一套配置分别部署开发和生产，包含网络、数据库、Blob、工作负载、私有终结点、监控及生产 AI |
| `workload/tests/` | 使用模拟 Azure provider 验证开发与生产的配置差异 |
| `config/*.example` | 可提交到版本库的参数示例 |
| `tf` | Bash 入口，按环境选择根目录、变量文件、后端键和保存的 plan |
| `.local/` | 本机实际参数、后端配置及 plan，由使用者创建，Git 忽略此目录 |

三个状态键分别为 `yottahub/shared/terraform.tfstate`、`yottahub/dev/terraform.tfstate` 和 `yottahub/prod/terraform.tfstate`。工作负载通过 Azure 资源查询引用共享服务，执行身份无需读取共享 Terraform 状态。

## 部署配置

| 项目 | 开发 | 生产 |
| --- | --- | --- |
| VNet | 10.43.0.0/16 | 10.42.0.0/16 |
| ACA / PostgreSQL / 私有终结点子网 | 10.43.1.0/24 · 10.43.2.0/27 · 10.43.3.0/27 | 10.42.1.0/24 · 10.42.2.0/27 · 10.42.3.0/27 |
| 门户 | Consumption，1 vCPU / 2 GiB，1–3 个副本 | portal-d8 池固定 2 个 D8 节点，单个门户副本 1 vCPU / 2 GiB，初始范围 2–8 |
| 账单 Job | Consumption，单次 1 vCPU / 2 GiB | jobs-d8 池 0–2 个 D8 节点，单次 2 vCPU / 4 GiB |
| PostgreSQL 16 | D4ds v5，512 GiB，7 天备份 | D16ds v5，2,048 GiB，跨可用区 HA，35 天备份 |
| Blob | Hot LRS，私有 IP 10.43.3.4 | Hot LRS，私有 IP 10.42.3.4 |
| AI | 使用脱敏账单验证应用逻辑，无独立模型资源 | Foundry 项目、Azure OpenAI 和 Search S2（1 分区 × 2 副本） |

生产用一个支持项目管理的 Foundry 资源 `oai-yotta-prod-eus` 承载项目 `fdy-yotta-prod-eus` 和 Azure OpenAI 部署 `billing-gpt-5`（模型 `gpt-5-mini`）。该账户的私有终结点为 **10.42.3.5**，Search 为 **10.42.3.6**。门户和 PostgreSQL 使用 Azure 分配的 FQDN，Job 无用户入站端点。Blob 按实际用量增长，费用表中的容量作为预算基线。

## 1. 准备 Azure 订阅和远程状态

使用 Terraform 1.10 或更高的 1.x 版本、Azure CLI 和 Bash。仓库含 AzureRM provider 锁文件；本仓库使用 Terraform 1.13.5 做本地验证。

1. 选择目标订阅，并预先注册 Microsoft.App、Microsoft.ContainerRegistry、Microsoft.Network、Microsoft.Storage、Microsoft.KeyVault、Microsoft.DBforPostgreSQL、Microsoft.CognitiveServices、Microsoft.Search、Microsoft.Insights、Microsoft.OperationalInsights、Microsoft.ManagedIdentity 等所需资源提供程序。若执行身份无注册权限，请由订阅管理员完成注册。
2. 准备开发和生产 PostgreSQL 管理员对应的 **Microsoft Entra 组**，记录组名称及对象 ID。部署身份需要创建相关资源以及写入角色分配的权限；执行工作负载根配置时，还需读取共享资源并在 ACR 范围分配 AcrPull。
3. 核对全局名称可用性。共享 ACR 名称由三个环境的 `registry_name` 统一指定。若数据服务名称已被占用，可在目标环境设置 `global_name_suffix`，部署输出会反映实际名称。接管已有资源时先核对 Azure 资源 ID 并导入对应状态。
4. 核对 East US 的 D8 环境配额、PostgreSQL SKU 与可用区，以及订阅可用的 `gpt-5-mini` 模型版本、Regional Standard 部署类型和配额。将已核对的版本和容量填入生产配置；服务可用性及配额由 Azure 订阅决定。

以下以本机 Azure CLI 登录和现有后端为例。Azure Pipelines 中使用按环境授权的服务连接和工作负载身份联合。

```bash
az login
az account set --subscription "$SUBSCRIPTION_ID"
az account show --query '{subscription:name, id:id}' -o table
az cognitiveservices model list --location eastus \
  --query "[?model.name=='gpt-5-mini'].{model:model.name, version:model.version}" -o table
```

准备独立于业务资源组的 **StorageV2 后端账户和私有 Blob 容器**，为 Terraform 执行身份分配该容器的 `Storage Blob Data Contributor`。建议后端开启 Blob 版本控制和软删除。已有组织级后端时直接复用。需要新建时，先给 shell 变量设置本订阅实际值，再执行：

```bash
az group create -n "$TFSTATE_RG" -l eastus
az storage account create -g "$TFSTATE_RG" -n "$TFSTATE_ACCOUNT" -l eastus \
  --sku Standard_LRS --kind StorageV2 --allow-blob-public-access false
# 在后端账户取得 Blob 数据权限后创建容器
az storage container create --account-name "$TFSTATE_ACCOUNT" \
  --name tfstate --auth-mode login --public-access off
```

若后端限制为私网，部署机需能访问对应网络和私有 DNS。三个环境可以使用不同容器及身份进行权限隔离。

## 2. 准备参数

在仓库根目录运行：

```bash
mkdir -p .local
for target in shared dev prod; do
  cp "config/$target.tfvars.example" ".local/$target.tfvars"
  cp config/backend.hcl.example ".local/$target.backend.hcl"
done
```

填写本地文件中的 `REPLACE_...` 项，包括订阅、后端存储、管理员组、通知邮箱和生产模型参数。初次配置保留 `images = null`，会先建好计算环境和数据资源，门户与 Job 在镜像就绪后建立。启用模型容量、D8 节点、数据库及 Search 后会产生 Azure 费用。

生产门户副本范围、Job CPU/内存、备份天数、告警阈值和示例 cron 是本仓库的初始运行参数。上线时按月结负载、恢复目标和账单交付窗口复核。cron 使用 **UTC**；`enable_schedule = false` 会创建手动触发的 Job。

## 3. 按顺序部署

先建立共享服务，再建立开发环境。在各环境中审核计划输出后，apply 会执行对应的已保存计划。

```bash
./tf shared init
./tf shared validate
./tf shared plan
./tf shared apply
./tf shared output

./tf dev init
./tf dev plan
./tf dev apply
./tf dev output
```

开发验证完成后对生产执行相同过程：

```bash
./tf prod init
./tf prod plan
# Azure Pipelines 在这里配置生产 Environment 审批
./tf prod apply
./tf prod output
```

共享资源和各环境状态分别加锁。移交 pipeline 时，plan 和 apply 阶段须使用相同代码提交、Terraform 版本、锁文件、目标后端和获批的 plan，且运行平台一致。plan 工件可能含敏感配置，应限制获取权限。

## 4. 首次发布应用和账单作业

1. 将业务团队提供的两个镜像推送到共享 ACR。门户监听 8080，并提供 `/healthz` 和 `/ready`；Job 处理有限批次、按运行结果退出，使用“租户＋来源＋账期＋对象版本”登记幂等键。业务镜像需实现 Entra JWT 签名、签发者、受众及租户授权校验。配置变量只向应用提供预期受众。
2. 在数据库可达的网络中，以配置的 Entra 管理员组成员登录 `billing` 库，为输出的 portal 和 job 托管身份建立 Entra 数据库主体，并分别授予业务 schema 所需的查询、写入及序列权限。Azure RBAC 和 AcrPull 不会授予 PostgreSQL 表权限。数据库 schema、迁移脚本与金额核对规则随业务应用交付。
3. 将以下结构写入相应 `.local/*.tfvars`。用真实 ACR digest 替换示意值，并填入该环境 API 的受众。应用通过 `AZURE_CLIENT_ID` 选择用户分配身份，通过 Entra 令牌连接 PostgreSQL，按需刷新令牌。Job 对本环境的 `raw-bills` 容器具备读写权限。

```hcl
portal_audience = "api://<registered-application-id>"
images = {
  portal = "billing/portal@sha256:<64位十六进制摘要>"
  job    = "billing/job@sha256:<64位十六进制摘要>"
}
enable_schedule = false
```

4. 再次执行目标环境的 plan、apply。检查门户就绪和手动 Job 执行，用脱敏样本核对同一批次重复导入、跨租户拒绝和账期金额。后续发布由 Azure Pipelines 更新镜像和流量权重。Terraform 保留最初发布所需的镜像参数，并忽略后续镜像及权重变化；已发布环境应持续保留 `images` 配置，改回 null 会计划移除应用和 Job。
5. 生产切换时停止 AWS 源调度、核对在途批次和最终增量，确认唯一写入端后设置 `enable_schedule = true`，指定实际 UTC cron，复核计划并应用。

```bash
./tf prod output
az containerapp revision list -g rg-yotta-prod-eus -n ca-yotta-portal-prod -o table
az containerapp job execution list -g rg-yotta-prod-eus -n caj-yotta-billing-prod -o table
```

## 5. AI、私网与运行检查

- **费用解释。** 生产输出 `ai_endpoints` 给出项目、模型及搜索端点。应用团队使用 Foundry SDK 发布 `billing-cost-agent` 和只读工具契约，创建 AI Search 规则索引、写入经批准的规则文档。Terraform 创建基础资源、项目、模型部署和应用侧读取权限；Agent 定义、索引内容及 AWS 历史数据迁移由业务发布流程管理。
- **网络。** 从对应 VNet 解析 Blob、PostgreSQL、模型及搜索 FQDN。生产 Blob、AI 账户及 Search 分别应解析到 `10.42.3.4`、`10.42.3.5`、`10.42.3.6`。开发 Blob 为 `10.43.3.4`。使用服务域名做 TLS 校验。写入私有索引、上传账单或初始化数据库的执行机需要私网连通性。若 Azure 返回 private endpoint 的 member 名称不匹配，可用 `az network private-link-resource list --id "$RESOURCE_ID"` 核对 `groupId/requiredMembers` 后设置 `private_link_members`。
- **观测。** 共享工作区保留 30 天。门户发布后配置 5xx 告警，Job 发布后配置失败日志告警，生产模型配置 429 告警。事件发往共享 Action Group。上线后用一次受控失败核实日志表、原因字段和收件路径。运行日志中使用批次编号，避免记录完整账单或凭据。
- **治理。** 若已有 Landing Zone 基线，可在环境参数设置 `policy_initiative_id` 及可选的 `policy_parameters`（Azure 参数 JSON），仓库会创建环境资源组范围的基线分配。此入口用于审计或拒绝类策略；含修复部署的策略需要配套身份和授权。Key Vault 采用 RBAC；将实际业务密钥及相应读取权限交给该环境授权角色。Defender 订阅计划由 Landing Zone 管理。
- **回退。** 门户将流量指回健康修订版；Job 在批次边界恢复上一镜像。Terraform 配置回退通过新提交和新 plan 审批。数据库恢复使用单独恢复实例，核对目标端新增记录后再切换连接。

## 6. 本地验证与上传 GitHub

离线配置检查无需 Azure 凭据，首次初始化需下载 provider：

```bash
terraform fmt -check -recursive
for root in shared workload; do
  TF_DATA_DIR="$PWD/.terraform-data/check-$root" terraform -chdir="$root" init -backend=false
  TF_DATA_DIR="$PWD/.terraform-data/check-$root" terraform -chdir="$root" validate
done
TF_DATA_DIR="$PWD/.terraform-data/check-workload" terraform -chdir=workload test
```

将**本目录作为 GitHub 仓库根目录**，保留 `.gitignore`、两个根模块的 `.terraform.lock.hcl` 和 `tf` 的可执行权限。本地产生的状态、plan、环境参数及凭据均已列入忽略规则。首次使用 Git 上传可运行：

```bash
git init -b main
git add .
git diff --cached --stat
git commit -m "Add YOTTAHUB Azure billing infrastructure"
git remote add origin <你的空GitHub仓库地址>
git push -u origin main
```
