# ADR-0007: 反馈闭环（本地历史、公开 Issue 状态源、无服务端）

- **状态**: Accepted
- **日期**: 2026-12-13
- **决策人**: mayor（Phase 7「反馈闭环」计划，requirements 已批准）
- **相关**: `docs/feedback.md`、`docs/feedback/triage-rubric.md`、`.github/ISSUE_TEMPLATE/user_feedback.yml`、`tools/feedback/file_issue.sh`

## 背景

Phase 6 建立了无服务端的反馈渠道：应用本地生成反馈包，用户主动导出，内部人员按模板转成 GitHub Issue。随着反馈量增加，需要解决三个问题：

1. 反馈在应用与 GitHub Issue 之间缺少稳定的追溯锚点，容易对不上号；
2. 用户无法自助确认反馈是否已受理、是否已修复；
3. 手工填写 Issue 字段容易遗漏，或把联系方式等隐私信息带进公开 Issue。

第一版仍不建设任何反馈服务端。需要在不引入账号体系、后台服务与自动遥测的前提下，形成可追溯、可验证的反馈闭环。

## 决定

1. **反馈编号作为追溯锚点**：应用为每条反馈生成唯一编号 `WPT-FB-YYYYMMDD-XXXXXX`（Crockford Base32 六位随机码），写入反馈包 YAML frontmatter（`feedback_id`）与可见正文。
2. **本地「我的反馈」历史**：应用在本地应用支持目录保存 `feedback/history.json`，最多 100 条，按反馈编号 upsert，按创建时间倒序展示；文件缺失或损坏时回退空表，不影响应用使用。
3. **公开 Issue 状态源**：应用通过 GitHub Search API 按反馈编号查询公开仓库 `LuSrackhall/wang_pu_tong` 的 Issue；优先按 `status:accepted｜已受理` / `status:in-progress｜处理中` / `status:fixed｜已修复` / `status:wontfix｜不处理` 标签映射，无状态标签时按 Issue state 映射（open=已受理、closed completed=已修复、closed not planned=已关闭）；网络错误与超时展示缓存状态。
4. **单命令 Issue 建档**：提供 `tools/feedback/file_issue.sh`，从导出的反馈包解析 frontmatter、生成标题 `[反馈] <编号> <摘要>`、移除联系方式行、自动附加 `source:user-feedback｜用户反馈来源` 与 `needs-triage｜待分诊` 标签；支持 `--dry-run` 与 `--repo`。Issue 模板增加 `feedback-id` 输入并删除 `contact` 输入。
5. **隐私边界不变**：不建设反馈服务端，不做自动遥测；联系方式只保留在本地反馈包，不进入公开 Issue；诊断包继续使用白名单字段与短哈希。
6. **修复版本回写**：修复类反馈关闭时，在 Issue 正文末尾追加 `修复版本：x.y.z`（与发布版本一致）并打 `status:fixed｜已修复` 标签；应用从 Issue 正文解析修复版本并展示，供用户升级验证。

## 理由

- 反馈编号让「应用反馈包 → 公开 Issue → 分诊结果」共用同一个键，人工与脚本都可追溯。
- 本地历史让用户自助看到处理进度，同时避免引入账号与云端存储。
- 公开 GitHub Issue 已是唯一工程队列，直接作为状态事实来源，不新增同步与运维成本。
- 脚本化建档降低整理成本并统一标题、标签与脱敏规则，减少人为遗漏。

## 后果与风险

- **依赖 GitHub 可用性**：状态查询与 Issue 建档依赖 GitHub API；离线或限流时展示缓存状态或稍后重试。
- **公开 Issue 的隐私风险**：用户或内部人员仍可能粘贴敏感信息；脚本会移除联系方式行，但无法识别描述正文中的敏感内容，整理与分诊时必须人工检查。
- **状态语义依赖标签规范**：需要在仓库维护 `status:*` 标签；未打标签时只能按 open/closed 粗略映射。
- **本地历史仅限本机**：更换设备或清理应用数据后历史丢失；应用内提供「找回我的反馈」入口：可按反馈编号查询，或浏览公开 `source:user-feedback｜用户反馈来源` 反馈 Issue 列表；找回后可加入「我的反馈」本地列表。
- **标题摘要截断**：脚本以描述首行生成摘要，过长时截断，完整内容以 Issue 正文为准。
- **修复版本依赖人工回写**：修复版本号依赖发布 tag 与人工操作，遗漏时应用仅显示已修复状态、不显示版本，需按分诊规则在正文补写。

## 验证方式

- `bash tools/ci/check-feedback-template.sh`：模板包含 `feedback-id` 输入、不含 `contact` 输入，标签与 triage rubric 词表齐全，并断言 `docs/feedback.md` 与 `docs/feedback/triage-rubric.md` 包含修复版本回写约定（`修复版本：`）。
- `bash tools/feedback/test_file_issue.sh`：固定夹具断言标题为 `[反馈] <编号> <摘要>`、标签为 `source:user-feedback｜用户反馈来源` / `needs-triage｜待分诊`，且 dry-run 输出不含联系方式。
- CI Ubuntu job 在每次 PR 执行上述脚本自测。
- 应用侧状态查询与「我的反馈」页面由 Phase 7 其他任务实现并由单元/widget 测试覆盖。

## 参考

- `plans/offline-pos/requirements.md` 第 11 节「反馈闭环（Phase 7）」
- `docs/feedback.md`
- `docs/feedback/triage-rubric.md`
- `.github/ISSUE_TEMPLATE/user_feedback.yml`
- `tools/feedback/file_issue.sh`
