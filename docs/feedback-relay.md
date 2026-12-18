# 反馈中继（可选在线提交）

本文档描述旺铺通反馈中继服务：它让老板在**没有 GitHub 账号**的情况下，把应用内反馈一键提交为公开 GitHub Issue。中继是**可选组件**——不部署时应用继续使用 Phase 6/7 的手动渠道（发送反馈 / 导出反馈包），功能不受影响。

架构决策与隐私取舍见 [ADR-0008](./decisions/ADR-0008-feedback-relay.md)；本地反馈与状态闭环见 [feedback.md](./feedback.md) 与 [ADR-0007](./decisions/ADR-0007-feedback-loop.md)。

## 为什么需要中继

Phase 6/7 的反馈渠道要求用户手动导出反馈包，再由内部人员整理成 Issue。这对门店老板的上手成本偏高。中继提供一个薄服务端：

- 应用配置中继地址后显示「在线提交」主操作；
- 老板点一下即把反馈提交为公开 Issue，无需注册、登录或拥有 GitHub 账号；
- 中继用服务端保存的 GitHub 凭据创建 Issue，App 内不包含任何 GitHub 凭据。

中继**只做两件事**：校验反馈（含图片）、用服务端凭据上传图片并建 Issue、返回编号与链接。它不存储反馈、不做分诊、不做遥测。

## 架构

```
┌────────────┐   POST /v1/feedback    ┌──────────────────────┐   POST /repos/.../issues   ┌────────────┐
│  旺铺通 App │ ─────────────────────▶ │  Cloudflare Worker    │ ─────────────────────────▶ │ GitHub API │
│ (Bearer 令牌)│ ◀───────────────────── │  (反馈中继)            │ ◀───────────────────────── │  Issues    │
└────────────┘ {ok,issue_number,url}  └──────────┬───────────┘    {number,html_url}         └────────────┘
                                                  │ POST uploads.github.com/repos/.../releases/:id/assets
                                                  ▼
                                       ┌──────────────────────┐
                                       │ GitHub Release        │
                                       │ tag feedback-assets   │
                                       │ (公开图片附件)         │
                                       └──────────────────────┘
```

- **传输**：App 通过 HTTPS 调用 `POST <relay>/v1/feedback`，请求体为公开版反馈字段与图片（`images: [{name, mime_type, data_base64}]`）；除 `/health` 外所有请求须带 `Authorization: Bearer <APP_TOKEN>`，缺失/错误返回 `401 unauthorized`，Worker 未配置 `APP_TOKEN` 返回 `503 relay_not_configured`；成功返回 `201 {ok, issue_number, issue_url}`。
- **图片**：Worker 校验图片（最多 3 张、单张 ≤4MB、总量 ≤8MB、合法 base64），创建或复用 tag 为 `feedback-assets` 的 GitHub Release，通过 `uploads.github.com` 上传为资产，再把 `![图片N](资产URL)` 与附件清单写入 Issue 正文；任一上传失败返回 `502 image_upload_failed`，**不创建缺图 Issue**。
- **建 Issue**：中继用服务端 Secret `GITHUB_TOKEN`（GitHub PAT）调用 GitHub REST API 创建 Issue，标题 `[反馈] <编号> <摘要>`，标签 `source:user-feedback｜用户反馈来源`、`needs-triage｜待分诊`，正文为 App 生成的公开版 Markdown（不含联系方式，图片以公开链接引用）。
- **健康检查**：`GET <relay>/health` 返回 `{status:"ok"}`，供部署流水线与运维探活。
- **无状态**：Worker 不持久化任何请求正文、联系方式或附件；日志只保留无敏感信息的计数与状态。图片落在 GitHub Release（公开存储），不在 Worker 内保存。

## 代码与文件

| 路径 | 说明 |
| --- | --- |
| `services/feedback_relay/src/index.js` | Worker 入口：路由、请求校验、GitHub 建 Issue、健康检查 |
| `services/feedback_relay/test/worker.test.js` | Node `node:test` 单元测试（mock fetch） |
| `services/feedback_relay/wrangler.toml` | Worker 名称、`GITHUB_REPO` 等非敏感配置 |
| `services/feedback_relay/package.json` | `npm test` / `npm run dev` / `npm run deploy` |
| `tools/feedback/deploy_relay.sh` | 本地/CI 部署脚本，支持 `--dry-run` 与 `--write-secrets` |
| `.github/workflows/deploy-feedback-relay.yml` | GitHub Actions 部署流水线 |

## Cloudflare 免费计划注册与 Workers 创建

中继只使用 Workers **免费计划**，不依赖 R2 / D1 / Queues / Durable Objects，成本边界见下。

1. 注册 Cloudflare 账号（免费计划即可）：<https://dash.cloudflare.com/sign-up>。
2. 首次部署可通过 `npx wrangler login`（本地）或 API Token（CI）完成。CI 部署使用 API Token，见下文「GitHub Secrets」。
3. 在 Cloudflare 控制台「My Profile → API Tokens」创建 Token，权限选择 **Account → Workers Scripts → Edit**，并把 Account ID 一并记录（控制台右侧或 Workers 概览页可见）。
4. Worker 名称与仓库地址在 `services/feedback_relay/wrangler.toml` 中配置：
   - `name = "wang_pu_tong-feedback-relay"`（Worker 名，部署后可改）；
   - `[vars] GITHUB_REPO = "LuSrackhall/wang_pu_tong"`（建 Issue 的目标仓库，非敏感）。

## GitHub 四个 Secrets

CI 部署与 Worker 运行涉及以下凭据。**前四个存 GitHub 仓库 Secrets**（Settings → Secrets and variables → Actions），后两个由部署脚本写入 Worker Secrets。

| 名称 | 存放位置 | 用途 |
| --- | --- | --- |
| `CLOUDFLARE_API_TOKEN` | GitHub Secret | wrangler 部署鉴权 |
| `CLOUDFLARE_ACCOUNT_ID` | GitHub Secret | 指定 Cloudflare 账号 |
| `FEEDBACK_GITHUB_TOKEN` | GitHub Secret | 部署时写入 Worker Secret `GITHUB_TOKEN`，用于建 Issue 的 GitHub PAT |
| `FEEDBACK_APP_TOKEN` | GitHub Secret | 部署时写入 Worker Secret `APP_TOKEN`，App 调用中继的低权限令牌 |

`FEEDBACK_GITHUB_TOKEN` 建议使用 **Fine-grained PAT**，需授予目标仓库的 **Issues: Read and write**（建 Issue）与 **Contents: Read and write**（创建 Release 与上传资产）。仅授予 Issues 权限会导致图片上传返回 `502 image_upload_failed`。

## Worker Secrets

Worker 运行时需要两个 Secret（部署脚本通过 `wrangler secret put` 写入，不落盘、不打印）：

| Secret | 来源 | 说明 |
| --- | --- | --- |
| `GITHUB_TOKEN` | GitHub Secret `FEEDBACK_GITHUB_TOKEN` | 服务端 GitHub PAT，仅中继使用 |
| `APP_TOKEN` | GitHub Secret `FEEDBACK_APP_TOKEN` | App 调用中继时携带的调用令牌，**Worker 在 `/v1/feedback` 校验** |

> 说明：Worker 以 `GITHUB_TOKEN` 建 Issue；`APP_TOKEN` 是 App→中继的必需调用凭据，Worker 在 `/v1/feedback` 校验 `Authorization: Bearer <APP_TOKEN>`。App 端只需持有低权限调用令牌，**永不携带 GitHub 凭据**。

## 部署

### 本地部署

```bash
# 只打印将执行的步骤，不实际部署或写 Secret
tools/feedback/deploy_relay.sh --dry-run

# 写入 Worker Secrets 并部署（需先登录 Cloudflare，并导出凭据环境变量）
export GITHUB_TOKEN=...      # GitHub PAT（建 Issue）
export APP_TOKEN=...         # App 调用令牌
tools/feedback/deploy_relay.sh --write-secrets

# 直接部署（不写 Secret，适用于已配置 Secret 的重复部署）
tools/feedback/deploy_relay.sh
```

脚本会：校验两个 Secret 环境变量（`--write-secrets` 时）→ `wrangler secret put GITHUB_TOKEN` / `APP_TOKEN` → `wrangler deploy`。脚本不会打印 token 值。

### GitHub Actions 部署

`.github/workflows/deploy-feedback-relay.yml` 支持：

- **手动触发**（`workflow_dispatch`）：可勾选 `dry_run` 只校验依赖与命令；不勾选则真实部署。
- **路径触发**（`push` 到 `main`）：仅当 `services/feedback_relay/**`、`tools/feedback/deploy_relay.sh` 或部署 workflow 自身变更时触发。

流水线步骤：检出 → 安装 Node 20 → `npm install` → `npm test`（Worker 单测）→ 安装 wrangler → 执行 `deploy_relay.sh --write-secrets` → 若配置了仓库变量 `GC_FEEDBACK_RELAY_URL` 则做 `/health` 健康检查。

**凭据不打印**：所有凭据通过 `env` 注入，GitHub 自动对 Secret 值做日志掩码；`deploy_relay.sh` 自身也不 echo token。

### 部署后验证

```bash
curl -fsS https://<your-worker-url>/health
# 期望：{"status":"ok"}
```

然后在 App 构建时注入中继地址与调用令牌（见「App 构建注入」），反馈页会出现「在线提交」。

## App 构建注入

App 通过编译期常量读取中继配置，未配置时「在线提交」自动隐藏：

- `GC_FEEDBACK_RELAY_URL`（GitHub **仓库 variable**）：中继根地址，如 `https://wangputong-feedback-relay.<account>.workers.dev`；
- `GC_FEEDBACK_RELAY_TOKEN`（GitHub **仓库 secret**）：App 调用中继的低权限令牌，为在线提交**必需**（未注入时 `isAvailable` 仍按端点判断，但服务端会拒绝匿名调用并返回 `401`）。

对应构建工作流（`edge.yml`、`build-windows.yml`、`build-apple.yml`、`build-harmony.yml`）以 `--dart-define` 注入；两者为空时 App 视为不可用，保持手动渠道。

## 成本边界

- 使用 Cloudflare Workers **免费计划**：每日请求与 CPU 时间有免费额度（以 Cloudflare 当前公告为准），反馈提交是低频操作，正常门店用量远低于免费额度。
- 不启用付费组件（R2 / D1 / Queues / Durable Objects / 付费 Workers 套餐）。
- GitHub Issue 创建使用现有公开仓库，无额外费用；Fine-grained PAT 无计费。
- 无持久化存储：Worker 不存数据，避免存储费用与合规负担。

## 回滚

- **回退 Worker 版本**：Cloudflare 控制台「Workers → 你的 Worker → Deployments」选择历史版本重新部署；或 `git checkout <上一版本提交> && tools/feedback/deploy_relay.sh`。
- **临时停用在线提交**：把仓库 variable `GC_FEEDBACK_RELAY_URL` 置空并重新构建 App，或在 Cloudflare 侧停用/删除 Worker；App 检测不到中继地址后自动隐藏「在线提交」，回落到手动渠道。
- **凭据泄露处置**：立即在 GitHub 撤销对应 PAT（`FEEDBACK_GITHUB_TOKEN`），重新生成并更新 GitHub Secret；在 Cloudflare 侧重新 `wrangler secret put GITHUB_TOKEN`。App 调用令牌泄露时轮换 `FEEDBACK_APP_TOKEN` 并重新部署。
- **删除 Worker**：`wrangler delete --cwd services/feedback_relay`（或在控制台删除）；删除后 App 在线提交会失败并提示手动渠道。

## 隐私边界

- 在线提交**不携带联系方式**；需要回访的用户继续使用「发送反馈」手动渠道。
- 在线提交**携带图片**：图片以 base64 交给中继，上传为**公开 GitHub Release 附件**（`feedback-assets` tag），Issue 正文嵌入图片链接。图片属于公开内容，提交前请先脱敏；上传失败会提示改用发送/导出，不会静默丢图。
- 中继**不记录请求正文、联系方式与图片内容**；日志只保留无敏感信息的计数与状态。
- 公开 Issue 正文为 App 生成的公开版 Markdown，只含白名单诊断字段与短哈希，不含顾客信息、账目明细、商品名称、密钥或完整店铺 ID。
- GitHub PAT 只存 Worker Secret；App 内不含 GitHub 凭据，仅携带低权限调用令牌。
- 图片资产长期保存在公开 Release 中；如需清理，可在 GitHub Releases 的 `feedback-assets` Release 中删除对应资产。

## 相关文档

- [ADR-0008：反馈中继](./decisions/ADR-0008-feedback-relay.md)
- [ADR-0009：反馈图片附件](./decisions/ADR-0009-feedback-images.md)
- [用户反馈渠道](./feedback.md)
- [ADR-0006：用户反馈渠道](./decisions/ADR-0006-feedback-channel.md)
- [ADR-0007：反馈闭环](./decisions/ADR-0007-feedback-loop.md)
- [分诊规则（triage-rubric）](./feedback/triage-rubric.md)
