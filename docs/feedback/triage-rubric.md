# 反馈分诊规则（github-issue-triage）

本规则用于 `github-issue-triage` 对通过「用户反馈」Issue 表单进入的反馈做一致性分诊。每次分诊输出 verdict、priority 与 needs_info 判定，并据此打标签、回复或转交处理。渠道流程与隐私边界见 [docs/feedback.md](../feedback.md)，决策背景见 [ADR-0006](../decisions/ADR-0006-feedback-channel.md)。

## 输入

- Issue 正文中的反馈类型、描述、复现步骤、诊断信息、联系方式；
- 现有 open/closed Issue 列表（查重用）；
- 现有标签（渠道、平台等）。

## 分诊步骤

1. **完整性检查**：确认「反馈类型 + 描述」存在；问题类检查复现步骤与诊断信息是否足以定位。不满足时先判 `needs_info`。
2. **查重**：搜索相同现象或相同诉求的既有 Issue；确认为重复时判 `duplicate`，关联原 Issue 后关闭。
3. **判定 verdict**：按下方映射表选择唯一 verdict。
4. **确定 priority**：仅对 `bug` 与 `enhancement` 定级；`question`、`duplicate`、`needs_info`、`invalid` 不进入修复队列。
5. **输出结果**：在 Issue 上打 `verdict:*`、`priority:*`、`needs_info` 标签，并按「输出格式」评论。

## Verdict 映射

| verdict | 含义 | 判定条件 | 后续动作 |
| --- | --- | --- | --- |
| `bug` | 可复现的功能异常 | 描述与复现步骤能对应到具体行为，且预期与实际不符 | 进入修复队列，按 priority 排期 |
| `enhancement` | 新功能或改进建议 | 反馈类型为建议，且与现有功能不重复 | 进入需求评估，按 priority 排期 |
| `question` | 使用咨询/操作疑问 | 用户不清楚如何操作，产品行为符合设计 | 回复指引，必要时转支持 |
| `duplicate` | 重复反馈 | 与既有 Issue 现象或诉求一致 | 关联原 Issue，关闭本 Issue |
| `needs_info` | 信息不足无法判定 | 满足下方 needs_info 任一条件 | 打 `needs_info`，按模板追问 |
| `invalid` | 非产品问题 | 垃圾内容、与产品无关、无法理解且追问无果 | 说明原因后关闭 |

## Priority 映射

| priority | 定义 | 典型场景 | 响应目标 |
| --- | --- | --- | --- |
| `P0` | 数据正确性、安全或无法经营 | 账目丢失或错乱、无法开单且无绕过、密钥或顾客数据泄露 | 立即处理（当日） |
| `P1` | 核心流程受阻 | 收银、退货、库存、同步等主流程错误，有明确业务影响 | 当前迭代内处理 |
| `P2` | 功能异常但有绕过 | 非核心功能异常、体验问题，存在可接受的替代操作 | 纳入近期待排期 |
| `P3` | 轻微问题或低频建议 | 文案、样式、低频改进建议 | 待排期，不承诺时限 |

判定补充：

- 涉及账目正确性与数据安全的反馈一律不低于 `P1`；疑似数据丢失或泄漏判 `P0`。
- `duplicate` 沿用原 Issue 的 priority；原 Issue 未定级时按本规则补判。
- 同时符合多个等级时取最高等级。

## needs_info 判定

满足以下任一条件即判 `needs_info`：

- 缺少反馈类型或描述（含手工创建、未按模板填写的 Issue）；
- 判定为问题类，但没有可执行的复现步骤；
- 缺少平台、版本或构建信息，且无法从描述判断影响范围；
- 诊断信息缺失且描述不足以定位（如只说「打不开」「有问题」）；
- 描述自相矛盾或无法理解，需要用户澄清。

needs_info 处理约定：

- 打 `needs_info` 标签并评论，**一次性**列出需要补充的具体信息（类型、复现步骤、诊断包、平台版本等）。
- 用户 14 天内未补充则关闭为 `invalid`（not planned）；再次反馈可重新开启或新建。
- 补充信息后重新分诊，更新 verdict/priority 并移除 `needs_info` 标签。

## 输出格式

分诊完成后在 Issue 评论：

```text
verdict: <bug|enhancement|question|duplicate|needs_info|invalid>
priority: <P0|P1|P2|P3|->  （非 bug/enhancement 用 -）
needs_info: <true|false>
reason: <一句话依据>
```

同时更新标签：`verdict:<verdict>`、`priority:<P0..P3>`（如适用）、`needs_info`（如适用）。

## 示例

| 反馈摘要 | verdict | priority | needs_info | 依据 |
| --- | --- | --- | --- | --- |
| 两台设备同步后库存数量少了 3 件，重置后仍未恢复 | `bug` | `P0` | false | 账目或数据正确性问题 |
| 希望报表页支持按商品导出 CSV | `enhancement` | `P3` | false | 合理的新功能建议 |
| 「打不开，帮我看看」且无复现步骤与诊断包 | `needs_info` | `-` | true | 描述不足以定位 |
| 与 #123 相同的闪退现象 | `duplicate` | 沿用 #123 | false | 现象一致 |
