# LLM 用户视角 E2E 分诊规则（github-issue-triage）

本规则用于 `github-issue-triage` 对带 `source:llm-user-perspective｜LLM 用户视角来源` 标签的 `[LLM 用户视角]` Issue 做一致性分诊。作为 `github-issue-triage` 的 `triage_rubric_path` 输入使用（`--var triage_rubric_path=docs/e2e/llm-issue-triage-rubric.md`，`github_issue_url` = 该 Issue URL）；分诊由现有 `github-issue-triage` 的 `gc.issue-triager` 角色执行（不新增角色），建 Issue 由 Mayor/规划负责。

> 说明：Gas City `github-issue-triage` 的 verdict/action 词表是固定机器契约（`reproduced` / `not_reproduced` / `needs_info` / `not_a_bug` / `duplicate` / `security_sensitive`；动作 `fix` / `test_hardening` / `close` / `ask_reporter` / `defer` / `security_process`），本规则不得扩展或改名。不改 `github-issue-triage` 公式与 `docs/feedback/triage-rubric.md`；本规则只用于 LLM 用户视角 E2E 的 Issue，不用于「用户反馈」Issue。

## 适用范围

`source:llm-user-perspective｜LLM 用户视角来源` 标签的 `[LLM 用户视角]` Issue（来自 LLM 用户视角 E2E 的 report.md / report.json 发现）。发现类型包括：应修的缺口、建议固化的路径、过期应删的用例、设计/体验质疑（第四种发现类型）。设计/体验质疑不套 defect 的六值 verdict，按 `enhancement｜功能增强` 产品评估（沿用 :44），不做「按 steps 在 main 独立复现」。建议类也要接（→ `enhancement｜功能增强` 产品评估，不套 defect verdict）。

## 输入

- Issue 正文六要素：发现类型、run 链接、场景卡/平台、现象、步骤、复现、证据；
- 同 run 的 report.md / report.json（run 链接与证据）；
- main 分支最新 commit（独立复现基线）；
- 现有 open/closed Issue 列表（查重用）。

## 分诊步骤

1. **第一步：按 report 的 steps 在 main 上独立复现（issue-triager）**。从 main 最新 commit 出发，按 Issue 的步骤逐条执行；不得使用 PR 分支，不得只信报告。记录 commit、命令、结果。**例外：发现类型为「设计/体验质疑」的 Issue 不做本步「按 steps 在 main 独立复现」，直接按 `enhancement｜功能增强` 产品评估。**
2. **查重**：搜索相同现象或相同诉求的既有 Issue；确认为重复时判 `duplicate`，关联原 Issue 后关闭。
3. **判定 verdict**：按下方「Verdict 映射」选择唯一 verdict。
4. **确定 priority**：`reproduced` / `not_reproduced` 按业务影响定级；其余 verdict 默认 `p3`（`security_sensitive` 可 `p0`/`p1`）。priority 取值 `p0` | `p1` | `p2` | `p3`。
5. **输出结果**：按「输出格式」在 Issue 评论；关闭前必须评论解释（即使 `not_a_bug`）。
6. 判定与后续记入 `docs/e2e/loop-records.md`。

## 固定词表（原样词表，不得扩展或改名）

- verdict（六值）：`reproduced`、`not_reproduced`、`needs_info`、`not_a_bug`、`duplicate`、`security_sensitive`
- recommended_next_action（六值）：`fix`、`test_hardening`、`close`、`ask_reporter`、`defer`、`security_process`
- priority：`p0`、`p1`、`p2`、`p3`

## Verdict 映射

| verdict | 含义 | 判定条件 | recommended_next_action |
| --- | --- | --- | --- |
| `reproduced` | 可复现的 LLM 用户视角发现 | 按 report 的 steps 在 main 上独立复现成功，预期与实际不符 | `fix` |
| `not_reproduced` | 无法复现，但需要测试加固 | 按 report 的 steps 在 main 上无法复现，但存在测试盲区或防御性改进空间 | `test_hardening` |
| `needs_info` | 信息不足无法判定 | 缺少可执行的复现步骤或证据，无法判定 | `ask_reporter` |
| `not_a_bug` | 非缺陷 | 行为符合设计、使用咨询或与产品无关；关闭前解释清楚 | `close` |
| `duplicate` | 重复反馈 | 与既有 Issue 现象或诉求一致 | `close`（关联原 issue） |
| `security_sensitive` | 疑似安全或隐私问题 | 涉及密钥、顾客数据、账目泄露或越权 | `security_process` |

词表映射：`reproduced` → `fix`；`not_reproduced` → `test_hardening`；`needs_info` → `ask_reporter`；`not_a_bug` → `close`（解释清楚）；`duplicate` → 关联原 issue 后 `close`；`security_sensitive` → `security_process`；建议类 → `enhancement｜功能增强` 产品评估；设计/体验质疑 → `enhancement｜功能增强` 产品评估。

建议类 → `enhancement｜功能增强` 产品评估（不套 defect verdict）。

设计/体验质疑 → `enhancement｜功能增强` 产品评估（不套 defect 六值 verdict，不做「按 steps 在 main 独立复现」）。

## Priority 映射

沿用 `docs/feedback/triage-rubric.md` 的 Priority 映射：`p0` 数据正确性、安全或无法经营；`p1` 核心流程受阻；`p2` 功能异常但有绕过；`p3` 轻微问题或低频改进。

- `reproduced` / `not_reproduced` 按业务影响定级，其余 verdict 默认 `p3`，`security_sensitive` 可 `p0`/`p1`。
- 同时符合多个等级时取最高等级。

## 关闭前评论解释

关闭前必须评论解释（即使 `not_a_bug`）。评论输出格式与 `gc.github-issue-triage-report.v1` 对齐：

```text
verdict: <reproduced|not_reproduced|needs_info|not_a_bug|duplicate|security_sensitive>
priority: <p0|p1|p2|p3>
needs_info: <true|false>
recommended_next_action: <fix|test_hardening|close|ask_reporter|defer|security_process>
reason: <一句话依据>
```

- `duplicate` 时评论 Summary 写 `duplicate_of: #<原 issue 编号>` 并链接原 Issue；`recommended_next_action: close`，关闭时引用原 issue。
- `needs_info` 时一次性列出需要补充的具体信息。
- 按 `docs/e2e/loop-records.md` 记录判定与后续。

## 示例

| 场景 | verdict | priority | recommended_next_action |
| --- | --- | --- | --- |
| 按 report 的 steps 在 main 上独立复现成功 | `reproduced` | `p1` | `fix` |
| 按 steps 无法复现，但有测试盲区 | `not_reproduced` | `p2` | `test_hardening` |
| 缺少复现步骤与证据 | `needs_info` | `p3` | `ask_reporter` |
| 与 #123 相同的发现 | `duplicate` | `p3` | `close` |
| 疑似泄露顾客数据 | `security_sensitive` | `p0` | `security_process` |
