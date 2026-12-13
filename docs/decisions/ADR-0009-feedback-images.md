# ADR-0009: 反馈图片经 GitHub Release 附件公开传递

- **状态**: Accepted
- **日期**: 2026-12-14
- **决策人**: mayor（Phase 9「反馈图片完整传递」计划，requirements 已批准）
- **相关**: `docs/feedback-relay.md`、`docs/feedback.md`、`docs/feedback/triage-rubric.md`、`services/feedback_relay/`、`apps/pos_app/lib/features/feedback/data/feedback_relay_client.dart`、`docs/decisions/ADR-0006-feedback-channel.md`、`docs/decisions/ADR-0008-feedback-relay.md`

## 背景

Phase 6/7 已支持在应用内添加图片附件，并随「发送反馈」/「导出反馈包」传递；Phase 8 的中继只接收文本与诊断 Markdown，在线提交时**图片被丢弃**，用户看到的现象是「在线提交后图片没了」。需要在保持薄服务端、无状态、免费计划优先与既有凭据边界的前提下，让在线提交也能带上图片。

约束：

- Worker 只做校验与转发，不引入 R2/D1/Queues 等付费存储组件。
- GitHub Issue 正文不能直接内嵌二进制，需要可公开访问的图片 URL。
- 隐私边界：公开 Issue 不含联系方式；图片若进入公开 Issue，也必须是用户已知会公开的内容。
- 上传失败时不能悄悄丢掉图片、只建一个没有图的 Issue——那会让用户误以为图片已送达。

## 决定

1. **App 读取图片、base64 随请求发送**：`FeedbackRelayClient.buildPayload` 读取附件文件，按 `{name, mime_type, data_base64}` 组装 `images` 数组。上限：最多 3 张、单张 ≤4MB、总量 ≤8MB；读取失败抛 `image_read_failed`，超限抛 `image_too_large` / `images_too_large` / `too_many_images`，**在发请求前失败**，不产生半截请求。
2. **Worker 校验图片**：`validatePayload` 校验 `images` 结构、数量、单张与总量、base64 合法性，错误码 `invalid_images` / `too_many_images` / `image_too_large` / `images_too_large`，返回 `400`。请求体上限相应从 60KB 提升到 16MB。
3. **Worker 创建/复用 `feedback-assets` Release 并上传**：按 tag `feedback-assets` 查询 Release，404 时创建（`prerelease: true`），再用 `uploads.github.com` 上传资产，资产名经 `safeAssetName` 清洗（去路径、限字符集与长度）。Release 是公开存储，资产 URL 直接可访问。
4. **Issue 正文嵌入图片链接**：`buildIssueBody` 在有图片时输出 `## 图片附件` 段（`![图片N](资产URL)`）与 `### 附件清单`（`- 图片 N：文件名`），再建 Issue。
5. **上传失败 fail closed**：任一图片上传失败返回 `502 image_upload_failed`，**不创建 Issue**；App 映射为「图片上传失败，请改用『发送反馈』或『导出反馈包』提交」。宁可让用户重走手动渠道，也不创建缺图 Issue。
6. **PAT 增加 Contents 写权限**：建 Issue 仍需 Issues 读写；上传 Release 资产需 Contents 读写。PAT 仍只存 Worker Secret，App 只持低权限中继令牌。
7. **隐私提示前置**：反馈页在线提交说明改为「仅发送公开版内容，不含联系方式；图片会上传为公开 GitHub 附件，请先脱敏」；Issue 模板、反馈文档与分诊规则同步声明图片公开，敏感图片按 `security_sensitive` 处理。

## 理由

- **不引入新存储**：GitHub Release 附件天然公开可访问、与仓库权限和 Issue 同源，符合免费计划与薄服务端约束；不需要 R2 之类的付费对象存储。
- **URL 稳定可引用**：资产挂在固定 tag 的 Release 上，Issue 正文用 Markdown 图片语法引用，评论与分诊时可直接查看。
- **失败可见**：上传失败即整体失败并给出手动渠道指引，避免「以为发了图其实没发」的静默丢数据。
- **上限在两端一致**：App 与 Worker 用同一组数量/大小上限，App 提前失败省流量，Worker 兜底防滥用。
- **凭据边界不变**：PAT 仍只在服务端；App 发送的是图片内容本身，不是任何 GitHub 凭据。

## 后果与风险

- **图片是公开内容**：`feedback-assets` Release 对所有人可读；用户可能上传含敏感信息的截图。已通过反馈页提示、Issue 模板与分诊规则声明，但无法自动识别图片中的敏感内容，仍需人工复核；敏感图片按 `security_sensitive` 关闭或转移处理。
- **PAT 权限扩大**：从 Issues 读写扩到 Issues + Contents 读写，泄露影响面变大；轮换与最小权限维护见 `docs/feedback-relay.md`「回滚」。上传失败若因权限不足会表现为 `502 image_upload_failed`。
- **Release 资产累积**：图片资产长期留在 `feedback-assets` Release，无自动清理；反馈低频，暂不引入清理任务，必要时人工删除旧资产。
- **请求体变大**：上限 16MB，Worker 内存与耗时随图片增大；已限制 3 张/8MB 总量，正常截图远低于上限。
- **资产名冲突**：同名资产重复上传会失败或被 GitHub 处理；`safeAssetName` 只做清洗不做唯一化，极端情况下同名图片上传失败并走 fail closed 提示。
- **中继不可用时仍回落手动渠道**：未配置、不可达或 `image_upload_failed` 时，App 保留本地反馈与编号，提示「发送反馈」/「导出反馈包」，功能不阻塞。

## 验证方式

- `npm test`（`services/feedback_relay/test/worker.test.js`）：覆盖无图正文、有图正文与附件清单、复用/创建 `feedback-assets` Release、上传顺序与 Issue 链接、上传失败返回 `502 image_upload_failed` 且不建 Issue、超 3 张/超 4MB/非法 base64 返回 `400`、路径穿越资产名清洗、超大请求体拒绝。
- `fvm flutter test apps/pos_app/test/features/feedback/feedback_relay_client_test.dart`：覆盖无图 `images` 为空、有图 base64 与 mime 推断、文件缺失 `image_read_failed`、单张超限 `image_too_large` 且不发请求、默认超时 30 秒。
- `fvm flutter test apps/pos_app/test/features/feedback/feedback_page_test.dart`：覆盖在线提交失败提示改为「发送反馈」/「导出反馈包」、隐私提示声明图片公开与不含联系方式。
- `tools/ci/check-feedback-relay.sh`：静态断言文档仍声明 `Authorization: Bearer`、`401`，Worker 源码含 `APP_TOKEN` 与 `401`。

## 参考

- `plans/offline-pos/requirements.md` 第 12 节「反馈中继与在线提交（Phase 8）」
- `docs/feedback-relay.md`
- `docs/feedback.md`
- `docs/feedback/triage-rubric.md`
- `docs/decisions/ADR-0006-feedback-channel.md`
- `docs/decisions/ADR-0008-feedback-relay.md`
- `services/feedback_relay/src/index.js`
- `apps/pos_app/lib/features/feedback/data/feedback_relay_client.dart`
