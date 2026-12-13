# 用户反馈渠道

本文档描述旺铺通的用户反馈渠道：应用内反馈入口、本地诊断包、导出方式，以及外部反馈整理进 GitHub Issues 的流程与隐私边界。设计决策见 [ADR-0006](./decisions/ADR-0006-feedback-channel.md)、[ADR-0007](./decisions/ADR-0007-feedback-loop.md) 与 [ADR-0008](./decisions/ADR-0008-feedback-relay.md)，工程侧分诊规则见 [triage-rubric.md](./feedback/triage-rubric.md)。可选的在线提交中继见 [feedback-relay.md](./feedback-relay.md)。

## 渠道概览

旺铺通默认不依赖反馈服务端，所有反馈内容在设备本地生成，由用户主动分享或保存后交给内部人员；内部人员整理后按统一模板创建 GitHub Issue。GitHub Issues 是工程侧唯一可执行队列。若部署了可选的[反馈中继](./feedback-relay.md)，应用会额外提供「在线提交」，让老板无需 GitHub 账号即可一键提交反馈；未配置中继时保持纯本地手动渠道。

| 阶段 | 发生位置 | 负责角色 | 产物 |
| --- | --- | --- | --- |
| 1. 收集 | 应用「设置 → 意见反馈」 | 用户（老板/店员） | ZIP 反馈包（反馈文本 + 图片附件 + 诊断包） |
| 2. 转交 | 线下 / 即时通讯 / 邮件 | 用户 → 门店负责人、实施或支持 | ZIP 反馈包（Markdown + 全部图片） |
| 3. 整理 | GitHub Issue 表单 / `tools/feedback/file_issue.sh` | 内部支持/实施 | 按 `.github/ISSUE_TEMPLATE/user_feedback.yml` 或一键脚本创建的 Issue |
| 4. 分诊 | GitHub Issue | `github-issue-triage` | verdict、priority、needs_info 判定 |
| 5. 处理 | 仓库开发流程 | 研发 | 修复或需求排期，随版本发布 |

## 反馈闭环

每条反馈在应用内生成唯一编号 `WPT-FB-YYYYMMDD-XXXXXX`，作为从本地反馈包到公开 GitHub Issue 的追溯锚点：

1. 应用生成反馈编号，并写入本地「我的反馈」历史（`feedback/history.json`，最多保留 100 条，按编号 upsert）。
2. 用户导出反馈包后，内部人员运行 `bash tools/feedback/file_issue.sh <反馈包文件>` 一键创建公开 Issue：标题为 `[反馈] <编号> <摘要>`，自动带上 `source:user-feedback` 与 `needs-triage` 标签，正文自动移除联系方式行。`--dry-run` 可先预览，`--repo` 可覆盖目标仓库。
3. Issue 模板包含 `feedback-id` 字段且不再包含 `contact` 字段；反馈编号把公开 Issue 与本地反馈包对应起来。
4. 分诊与修复进展通过 Issue 状态体现：受理/处理中通过 `status:accepted`/`status:in-progress` 标签体现；修复类反馈关闭时打 `status:fixed` 标签，并在 **Issue 正文**末尾追加一行 `修复版本：x.y.z`（与发布版本号一致）。应用「我的反馈」按反馈编号查询并展示状态与修复版本。

## 我的反馈

- 入口：「设置 → 意见反馈 → 我的反馈」（`/settings/feedback/history`），也可从反馈页进入。
- 展示内容：按创建时间倒序列出反馈编号、类型、摘要、状态、Issue 编号、修复版本（如有）与更新时间。
- 刷新：支持单条刷新与「刷新全部」；离线或查询失败时保留缓存状态并提示，不影响已有记录。
- 数据来源：公开 GitHub Issues 是唯一事实来源，应用不保存服务端副本。

## 状态含义

| 状态 | 含义 | 判定依据 |
| --- | --- | --- |
| 未录入 | 尚未在 GitHub 找到该反馈编号对应的 Issue | 搜索无结果 |
| 已受理 | Issue 已创建，尚未开始处理 | Issue `open`，且无状态标签 |
| 处理中 | 正在处理 | Issue 带 `status:in-progress`（或 `status:in_progress`）标签 |
| 已修复 | 修复已完成 | Issue 带 `status:fixed` 标签，或已关闭且原因为 completed；修复版本由 Issue 正文 `修复版本：x.y.z` 行提供，正文缺失时仅显示状态 |
| 已关闭 | 不再处理 | Issue 带 `status:wontfix`（或 `status:wont-fix`）标签，或已关闭且原因为 not planned |
| 未知 | 无法识别状态或查询失败 | 响应异常、网络错误或标签无法映射，展示上次缓存状态 |

## 用户侧流程

1. 打开应用「设置 → 意见反馈」。
2. 选择反馈类型（问题 / 建议 / 使用咨询 / 其他）。
3. 用大白话填写描述；问题类请尽量写清复现步骤。
4. 可按需添加图片附件（从相册或文件选择，最多 3 张，可预览与删除）；不支持的平台会给出明确提示。
5. 诊断信息默认附带，可预览、可关闭（关闭前提示可能影响问题定位）。
6. 在「完整反馈包预览」中确认反馈内容、诊断信息、最近日志与附件清单。
7. 选择「发送反馈」（系统分享 ZIP 反馈包）或「导出反馈包」；若已部署可选中继，还可「在线提交」。移动端请使用「发送反馈」；「导出反馈包」仅在桌面端（Windows/macOS/Linux）显示。复制按钮已移除，完整图文请统一走「发送反馈」或「导出反馈包」。
8. 将反馈包发送给门店负责人、实施或支持人员；ZIP 内含 Markdown 与全部图片。

## 图片附件

- 支持从相册或文件选择添加图片，单次反馈最多 3 张，可逐张预览与删除；完整反馈包预览显示实际缩略图（不是文件名占位）。
- 发送反馈与导出反馈包统一生成 ZIP 包（根目录 `feedback.md` + `attachments/` 图片），分享时作为单一 ZIP 文件，图片完整传递，不再出现「只有图片没有正文」或「只有正文没有图片」。
- 复制按钮已移除：文字与图片不再单独复制，完整图文请统一使用「发送反馈」或「导出反馈包」。
- 当前平台不支持图片选择时会提示「当前平台暂不支持选择图片」，不影响文字反馈与诊断导出。
- 若部署了[反馈中继](./feedback-relay.md)，「在线提交」会把图片以 base64 交给中继，由中继上传为公开 GitHub Release 附件（`feedback-assets` tag）并在 Issue 正文嵌入图片链接；上传失败会明确提示改用发送/导出，不会静默丢图。图片属于**公开内容**，提交前请先脱敏。

## 图片链路验收清单

以下清单覆盖预览、发送、导出、在线提交四条图片路径，可在 Windows/Android 各执行一次；每条都应看到图片完整传递，且不出现「只发图片」或「缺图 Issue」。

| 路径 | 操作 | 预期结果 |
| --- | --- | --- |
| 预览 | 添加 1–3 张图片，打开「完整反馈包预览」 | 显示实际缩略图，可逐张删除；超过 3 张时给出上限提示 |
| 发送反馈 | 移动端点击「发送反馈」，选择分享目标 | 分享单个 ZIP，解压后含 `feedback.md` 与 `attachments/` 下全部图片 |
| 导出反馈包 | 桌面端点击「导出反馈包」，保存后解压 | ZIP 内含 `feedback.md` 与全部图片副本，正文与图片一一对应 |
| 在线提交（已部署中继） | 添加图片后点击「在线提交」 | Issue 正文含图片 Markdown 链接与「附件清单」；图片可公开访问 |
| 在线提交失败（中继未配置/上传失败） | 断开中继或模拟上传失败后提交 | 明确提示改用「发送反馈」或「导出反馈包」，本地记录保留，不生成缺图 Issue |

> 隐私提醒：经在线提交的图片会上传为**公开** GitHub Release 附件。提交前请确认图片不含顾客信息、账目明细、商品名称、完整店铺 ID 或密钥；发现敏感图片按分诊规则 [triage-rubric.md](./feedback/triage-rubric.md) 的 `security_sensitive` 处理。

## 内部整理流程

1. 收到用户反馈包后，先按「隐私边界」检查内容；发现敏感信息先脱敏再转交。
2. 优先运行 `bash tools/feedback/file_issue.sh <反馈包文件>` 一键创建 Issue；也可以打开 GitHub「新建 Issue」手动选择「用户反馈」表单。
3. 按字段录入：反馈编号、类型、描述、复现步骤、诊断信息。**不要填写联系方式**——联系方式只保留在本地反馈包中，不得写入公开 Issue。
4. 问题类反馈提交后由 `github-issue-triage` 按 [triage-rubric.md](./feedback/triage-rubric.md) 给出 verdict、priority 与 needs_info 判定；建议类打 `enhancement` 标签，由产品评估与排期，不进缺陷分诊流程。
5. 分诊结果进入研发队列；needs_info 的 Issue 由跟进人向用户补充收集信息。
6. 修复版本发布后：将 `修复版本：x.y.z` 追加到 Issue 正文末尾（与发布 tag 一致），打 `status:fixed` 标签，评论修复内容与关闭结论后关闭 Issue；应用「我的反馈」据此展示修复版本。

通过「用户反馈」表单或 `file_issue.sh` 创建的 Issue 会自动带上 `source:user-feedback`（来源标记）与 `needs-triage`（待分诊队列）标签。若仓库尚未创建这两个标签，需先在仓库设置的 Labels 中创建，否则 GitHub 会忽略不存在的标签；可运行 `bash tools/ci/check-feedback-template.sh` 验证模板标签配置。

## Issue 字段说明

| 字段 | 是否必填 | 说明 |
| --- | --- | --- |
| 反馈编号 | 建议必填 | `WPT-FB-YYYYMMDD-XXXXXX`，来自应用导出的反馈包；`file_issue.sh` 会自动填入 |
| 反馈类型 | 是 | 问题 / 建议 / 使用咨询 / 其他 |
| 描述 | 是 | 用户原话或整理后的事实描述 |
| 复现步骤 | 否（问题类建议必填） | 重现问题的最小步骤 |
| 诊断信息 | 否 | 应用导出的脱敏诊断包（完整反馈包预览包含最近日志） |
| 图片附件 | 否 | 应用内添加的图片（最多 3 张）；在线提交时上传为公开 Release 附件，发送/导出时 ZIP 内含 Markdown 与图片副本；复制按钮已移除 |
| 修复版本 | 否（修复关闭时必填） | 修复类反馈关闭时在 Issue 正文追加 `修复版本：x.y.z`，与发布版本一致；应用据此展示 |
| 隐私确认 | 是 | 确认不含联系方式、顾客信息、账目明细、商品名称、密钥或完整店铺 ID |

## 诊断包内容

诊断包由应用在本地生成，用于帮助定位问题，包含：

- 应用版本、构建提交与构建时间；
- 平台与系统版本、处理器数、设备型号（平台可获取时，否则标注未知）；
- 店铺身份短哈希（`store_id` / `device_id` 仅保留 SHA-256 前 12 位）；
- 拓扑档位与设备角色；
- 同步状态摘要（配对设备数、最近成功同步时间、失败与缺口计数）；
- 最近应用日志（脱敏后）。

## 隐私边界

- **不采集**：顾客信息、账目明细（金额、商品名称、流水）、密钥、完整 `store_id` / `device_id`。
- 诊断包在本地生成，**不自动上传**；是否提供由用户决定。
- 日志按敏感字段清单脱敏后再进入诊断包；如发现未脱敏内容，按缺陷处理。
- 用户可在提交前预览并关闭诊断信息；关闭后仍可提交，但定位效率可能降低。
- Issue 中只保留定位所需的最小信息；联系方式只保留在本地反馈包中，不得写入公开 Issue，如需回访请通过原反馈渠道联系用户。
- **在线提交（可选中继）**：若部署了[反馈中继](./feedback-relay.md)，「在线提交」不携带联系方式；图片会以 base64 交给中继，上传为**公开 GitHub Release 附件**（`feedback-assets` tag）并嵌入 Issue 正文，提交前请确认图片已脱敏。GitHub PAT 只存中继服务端 Secret，App 内不含任何 GitHub 凭据。需要回访的用户继续使用「发送反馈」手动渠道。
- **复制按钮已移除**：文字与图片不再单独复制，完整图文只能通过「发送反馈」或「导出反馈包」（ZIP）提供；手动渠道下的图片只随 ZIP 反馈包流转，不进入剪贴板或公开网络。

## 相关文档

- [ADR-0006：用户反馈渠道](./decisions/ADR-0006-feedback-channel.md)
- [ADR-0007：反馈闭环](./decisions/ADR-0007-feedback-loop.md)
- [ADR-0008：反馈中继](./decisions/ADR-0008-feedback-relay.md)
- [ADR-0009：反馈图片附件](./decisions/ADR-0009-feedback-images.md)
- [反馈中继部署与运维](./feedback-relay.md)
- [分诊规则（triage-rubric）](./feedback/triage-rubric.md)
- [Issue 表单模板](../.github/ISSUE_TEMPLATE/user_feedback.yml)
- [Issue 建档脚本](../tools/feedback/file_issue.sh)
