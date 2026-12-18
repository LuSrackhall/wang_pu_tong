# 反馈分诊规则（github-issue-triage）

本规则用于 `github-issue-triage` 对通过「用户反馈」Issue 表单进入的**问题类（缺陷）反馈**做一致性分诊。每次分诊输出 verdict、priority 与 recommended_next_action，并据此回复或转交处理。渠道流程与隐私边界见 [docs/feedback.md](../feedback.md)，决策背景见 [ADR-0006](../decisions/ADR-0006-feedback-channel.md) 与 [ADR-0007](../decisions/ADR-0007-feedback-loop.md)。

> 说明：Gas City `github-issue-triage` 的 verdict/action 词表是固定机器契约（`reproduced` / `not_reproduced` / `needs_info` / `not_a_bug` / `duplicate` / `security_sensitive`；动作 `fix` / `test_hardening` / `close` / `ask_reporter` / `defer` / `security_process`），本规则不得扩展或改名。新功能建议不走本分诊流程：打 `enhancement｜功能增强` 标签，由产品评估与排期。

## 输入

- Issue 正文中的反馈编号（`WPT-FB-YYYYMMDD-XXXXXX`，如有）、反馈类型、描述、复现步骤、诊断信息；
- 现有 open/closed Issue 列表（查重用）；
- 现有标签（渠道、平台等）。

> 隐私提示：公开 Issue 不应包含联系方式（微信 / 邮箱 / 电话）。`tools/feedback/file_issue.sh` 会自动移除反馈包中的联系方式行；分诊时如发现 Issue 仍含联系方式等个人信息，应提醒删除并视情况按 `security_sensitive` 处理。
>
> 图片附件：经在线提交的图片存放于公开 GitHub Release（`feedback-assets` tag），Issue 正文以 Markdown 图片链接引用；手动渠道（发送反馈 / 导出反馈包）的图片只随 ZIP 反馈包流转，不进入公开网络。分诊时若发现图片含顾客信息、账目明细、商品名称、完整店铺 ID 或密钥等敏感内容，按 `security_sensitive` 处理并提醒删除；图片属于公开内容，用户提交前应自行脱敏。完整图片链路（预览 / 发送 / 导出 / 在线提交）的验收清单见 [docs/feedback.md](../feedback.md#图片链路验收清单)。

## 分诊步骤

1. **完整性检查**：确认「反馈类型 + 描述」存在；问题类检查复现步骤与诊断信息是否足以定位。不满足时先判 `needs_info`。若 Issue 正文引用了图片链接但链接失效、或用户反馈「图片没带上/只看到文件名」，按图片传递缺陷处理（`reproduced` → `fix`），并提示改用「发送反馈」或「导出反馈包」重新提供完整图文。
2. **查重**：搜索相同现象或相同诉求的既有 Issue；确认为重复时判 `duplicate`，关联原 Issue 后关闭。
3. **判定 verdict**：按下方映射表选择唯一 verdict。
4. **确定 priority**：`reproduced` 与 `not_reproduced` 按业务影响定级；其余 verdict 默认 `p3`（`security_sensitive` 除外，可能为 `p0`/`p1`）。
5. **输出结果**：按「输出格式」在 Issue 评论；若仓库已配置 `verdict:*`、`priority:*`、`needs_info｜信息不足` 标签，可同步添加（标签缺失不影响评论结论）。

## Verdict 映射

| verdict | 含义 | 判定条件 | recommended_next_action |
| --- | --- | --- | --- |
| `reproduced` | 可复现的功能异常 | 描述与复现步骤能对应到具体行为，且预期与实际不符 | `fix`（进入修复队列，按 priority 排期） |
| `not_reproduced` | 无法复现，但需要测试加固 | 按描述与诊断信息无法复现，但存在测试盲区或防御性改进空间 | `test_hardening` |
| `needs_info` | 信息不足无法判定 | 满足下方 needs_info 任一条件 | `ask_reporter`（一次性列出需补充信息） |
| `not_a_bug` | 非缺陷 | 使用咨询、产品行为符合设计、垃圾内容或与产品无关 | `close`（说明原因或给出操作指引） |
| `duplicate` | 重复反馈 | 与既有 Issue 现象或诉求一致 | `close`（关联原 Issue） |
| `security_sensitive` | 疑似安全或隐私问题 | 涉及密钥、顾客数据、账目泄露或越权 | `security_process`（转入安全流程，不走普通公开实现与 PR） |

## Priority 映射

| priority | 定义 | 典型场景 | 响应目标 |
| --- | --- | --- | --- |
| `p0` | 数据正确性、安全或无法经营 | 账目丢失或错乱、无法开单且无绕过、密钥或顾客数据泄露 | 立即处理（当日） |
| `p1` | 核心流程受阻 | 收银、退货、库存、同步等主流程错误，有明确业务影响 | 当前迭代内处理 |
| `p2` | 功能异常但有绕过 | 非核心功能异常、体验问题，存在可接受的替代操作 | 纳入近期待排期 |
| `p3` | 轻微问题或低频改进 | 文案、样式、低频建议 | 待排期，不承诺时限 |

判定补充：

- 涉及账目正确性与数据安全的反馈一律不低于 `p1`；疑似数据丢失或泄漏判 `p0`。
- `duplicate` 沿用原 Issue 的 priority；原 Issue 未定级时按本规则补判。
- 同时符合多个等级时取最高等级。
- `needs_info`、`not_a_bug`、`duplicate` 默认 `p3`。

## needs_info 判定

满足以下任一条件即判 `needs_info`：

- 缺少反馈类型或描述（含手工创建、未按模板填写的 Issue）；
- 判定为问题类，但没有可执行的复现步骤；
- 缺少平台、版本或构建信息，且无法从描述判断影响范围；
- 诊断信息缺失且描述不足以定位（如只说「打不开」「有问题」）；
- 描述自相矛盾或无法理解，需要用户澄清。

needs_info 处理约定：

- 打 `needs_info｜信息不足` 标签并评论，**一次性**列出需要补充的具体信息（类型、复现步骤、诊断包、平台版本等）。
- 用户 14 天内未补充则关闭为 `not_a_bug`（not planned）；再次反馈可重新开启或新建。
- 补充信息后重新分诊，更新 verdict/priority 并移除 `needs_info｜信息不足` 标签。

## 修复关闭与修复版本回写

`reproduced` → `fix` 的反馈在修复版本发布后关闭时，必须完成：

1. 在 Issue **正文**末尾追加一行 `修复版本：x.y.z`（与发布 tag 一致，如 `修复版本：0.2.0`）；
2. 打 `status:fixed｜已修复` 标签；
3. 评论说明修复内容与关闭结论后关闭 Issue。

> 说明：应用通过 GitHub Search API 仅能读取 Issue 正文（不额外请求评论），**只写在评论中不可被应用读取，正文行是必需载体**。

`duplicate` / `not_a_bug` 等非修复关闭不写修复版本。

## 输出格式

分诊完成后在 Issue 评论（字段名与 `gc.github-issue-triage-report.v1` 对齐）：

```text
verdict: <reproduced|not_reproduced|needs_info|not_a_bug|duplicate|security_sensitive>
priority: <p0|p1|p2|p3>
needs_info: <true|false>
recommended_next_action: <fix|test_hardening|close|ask_reporter|defer|security_process>
reason: <一句话依据>
```

同时更新标签（若已配置）：`verdict:<verdict>`、`priority:<p0..p3>`、`needs_info｜信息不足`（如适用）。

## 示例

| 反馈摘要 | verdict | priority | recommended_next_action | 依据 |
| --- | --- | --- | --- | --- |
| 两台设备同步后库存数量少了 3 件，重置后仍未恢复 | `reproduced` | `p0` | `fix` | 账目或数据正确性问题 |
| 点击打印后闪退，按描述无法复现且有打印测试缺口 | `not_reproduced` | `p2` | `test_hardening` | 无法复现但需补测试 |
| 「打不开，帮我看看」且无复现步骤与诊断包 | `needs_info` | `p3` | `ask_reporter` | 描述不足以定位 |
| 与 #123 相同的闪退现象 | `duplicate` | `p3` | `close` | 现象一致 |
| 疑似导出包包含顾客手机号 | `security_sensitive` | `p0` | `security_process` | 涉及顾客数据泄露 |
