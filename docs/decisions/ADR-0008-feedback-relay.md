# ADR-0008: 反馈中继（可选 Cloudflare Worker、服务端建 Issue、免费计划）

- **状态**: Accepted
- **日期**: 2026-12-13
- **决策人**: mayor（Phase 8「反馈中继与在线提交」计划，requirements 已批准）
- **相关**: `docs/feedback-relay.md`、`services/feedback_relay/`、`tools/feedback/deploy_relay.sh`、`.github/workflows/deploy-feedback-relay.yml`、`docs/decisions/ADR-0006-feedback-channel.md`、`docs/decisions/ADR-0007-feedback-loop.md`

> 后续变更：Phase 9 起在线提交通过公开 GitHub Release 附件携带图片，见 [ADR-0009](./ADR-0009-feedback-images.md)；本 ADR 的「不携带图片附件」描述保留为 Phase 8 历史记录。

## 背景

Phase 6/7 建立了无服务端的反馈渠道：用户在应用内生成反馈包，主动导出后由内部人员整理成公开 GitHub Issue，应用再按反馈编号查询状态。这套流程对内部人员友好，但对门店老板门槛偏高——要求他们导出文件、转交，且无法一键提交。

需要一个**可选的薄服务端**，让老板在没有 GitHub 账号的情况下也能一键把反馈提交为公开 Issue，同时不破坏既有的无服务端路径、不引入账号体系与常驻运维负担，并严格守住凭据与隐私边界。

## 决定

1. **中继是可选的独立组件**：`services/feedback_relay/` 是 Cloudflare Worker，仅在部署并配置后启用「在线提交」；不部署时应用完全回落到 Phase 6/7 的手动渠道，功能不受影响。
2. **薄服务端、无状态**：Worker 只做「校验请求 → 用服务端凭据建 GitHub Issue → 返回编号与链接」；不持久化反馈、不做分诊、不做遥测；日志不记录请求正文与联系方式。
3. **服务端持 GitHub 凭据，App 持低权限令牌**：建 Issue 的 GitHub PAT 只存 Worker Secret `GITHUB_TOKEN`；App 内不含任何 GitHub 凭据，仅携带低权限调用令牌 `APP_TOKEN`（`GC_FEEDBACK_RELAY_TOKEN`）。Worker 在 `/v1/feedback` 校验 `Authorization: Bearer <APP_TOKEN>`，缺失或错误返回 `401`，未配置 `APP_TOKEN` 返回 `503`。
4. **凭据全存 GitHub Secrets / Worker Secrets**：`CLOUDFLARE_API_TOKEN`、`CLOUDFLARE_ACCOUNT_ID`、`FEEDBACK_GITHUB_TOKEN`、`FEEDBACK_APP_TOKEN` 存 GitHub 仓库 Secrets；部署脚本通过 `wrangler secret put` 写入 Worker Secrets，不落盘、不打印。
5. **免费计划优先**：仅使用 Workers 免费计划，不引入 R2 / D1 / Queues / Durable Objects 等付费组件。
6. **隐私边界与手动渠道一致**：在线提交不携带联系方式与图片附件；公开 Issue 正文为 App 生成的公开版 Markdown（白名单诊断字段 + 短哈希）；需要回访或图片的用户继续用「发送反馈」手动渠道。
7. **部署流水线 + 本地脚本**：提供 `.github/workflows/deploy-feedback-relay.yml`（`workflow_dispatch` + 路径触发）与 `tools/feedback/deploy_relay.sh`（`--dry-run` / `--write-secrets`）；部署后做 `/health` 健康检查。

## 理由

- **降低老板门槛**：一键在线提交，无需注册/登录/GitHub 账号，把反馈真正变成「随手可做」。
- **不破坏既有路径**：中继是可选组件，未配置时行为与 Phase 6/7 完全一致，降低上线风险与回退成本。
- **凭据边界清晰**：GitHub PAT 只在服务端，App 永不接触；即使 App 包被逆向，也拿不到建 Issue 的凭据。
- **免费计划足够**：反馈是低频操作，Workers 免费额度足以覆盖正常门店用量，避免为反馈单独付费或自建常驻服务。
- **无状态易运维**：Worker 不存数据，无存储费用与合规负担，回滚只是切换 Worker 版本或停用。
- **隐私与手动渠道一致**：公开 Issue 不含联系方式，脱敏规则沿用 Phase 6/7，避免引入新的隐私面。

## 后果与风险

- **引入第三方依赖（Cloudflare）**：中继依赖 Cloudflare Workers 可用性；不可达时应用提示使用手动渠道，不阻塞反馈记录。
- **凭据轮换成本**：PAT 与调用令牌需定期轮换；泄露时需撤销并重新部署，见 `docs/feedback-relay.md`「回滚」。
- **公开 Issue 的隐私风险**：中继自动建 Issue，用户仍可能在描述正文中粘贴敏感信息；中继只剥离联系方式字段，无法识别描述正文中的敏感内容，仍需人工复核（与手动渠道一致）。
- **`APP_TOKEN` 为必需调用凭据**：Worker 在 `/v1/feedback` 校验 `Authorization: Bearer <APP_TOKEN>`，缺失或错误返回 `401`，未配置 `APP_TOKEN` 返回 `503`；轮换时需同时更新 Worker Secret `APP_TOKEN` 与 App 构建 secret `GC_FEEDBACK_RELAY_TOKEN`。未配置时在线提交返回 `503`，App 回落手动渠道。
- **免费额度上限**：极端高频调用可能触达免费额度；反馈场景下概率低，必要时可在 Cloudflare 侧限流。
- **Worker 名称与仓库耦合**：`wrangler.toml` 的 `GITHUB_REPO` 指向公开仓库，改仓库需同步修改配置。

## 验证方式

- `npm test`（`node --test services/feedback_relay/test/*.test.js`）：覆盖请求校验、标题摘要、GitHub 请求体、错误映射与 `/health`（mock fetch），并覆盖 `401`/`503` 令牌校验。
- `tools/ci/check-feedback-relay.sh`：静态断言文档/ADR 声明令牌校验（`Authorization: Bearer`、`401`）且 Worker 源码含 `APP_TOKEN` 与 `401`。
- `tools/feedback/deploy_relay.sh --dry-run`：断言只打印命令、不执行部署、不打印 token。
- `go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/*.yml`：部署 workflow 通过 actionlint。
- 部署后 `curl -fsS https://<worker-url>/health` 返回 `{"status":"ok"}`。
- 应用侧在线提交路径由 Phase 8 的 relay client 测试覆盖（成功/失败/超时）；本任务只负责部署流水线、文档与 ADR。

## 参考

- `plans/offline-pos/requirements.md` 第 12 节「反馈中继与在线提交（Phase 8）」
- `docs/feedback-relay.md`
- `docs/feedback.md`
- `docs/decisions/ADR-0006-feedback-channel.md`
- `docs/decisions/ADR-0007-feedback-loop.md`
- `services/feedback_relay/`
- `tools/feedback/deploy_relay.sh`
- `.github/workflows/deploy-feedback-relay.yml`
