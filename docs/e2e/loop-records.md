# LLM → 固定 E2E 回路记录

每次 LLM 用户视角 E2E 的发现沉淀为固定 E2E 的新增/修改/删减变更并走完 review 后，在本表追加一行。表头固定，不得改动列名与列序。

| 日期 | LLM run | 分类 | PR | 评审 | 结论 |
| --- | --- | --- | --- | --- | --- |
| 2026-12-16 | 本机 agent 驱动 macOS desktop 走查（审计 wpt-ykvb，无 GitHub run 链接） | 新增 | 待创建（`e2e/llm-local-20261216`） | 待评审 | 待办 |

- 日期：YYYY-MM-DD
- LLM run：LLM 用户视角 E2E 的 run 链接或 run id
- 分类：新增 / 修改 / 删减
- PR：对应 PR 链接
- 评审：评审结论
- 结论：合入 / 关闭 / 待办

## 第 1 条记录的来龙去脉（2026-12-16）

这一轮是回路机制落地的首轮，来源不是 GitHub runner 上的 `E2E / LLM 用户视角`（该 workflow 在 WP-5 才引入，尚未合入 main），而是 2026-12-16 产品审计（bead `wpt-ykvb`）里用 agent 经 Flutter VM Service 真实驱动 macOS desktop 版 App 的走查：22 步、覆盖开班→建品→收银→改价→挂单/取单→结账→退货→入库→报表→关班→反馈，并做了杀进程重启的持久化验证。走查的原始结论见 `bd show wpt-ykvb --json` 的 notes。

用本轮机制生成待办清单：

```bash
dart run tools/e2e_llm/followup.dart <report.json> --run-url <run 链接>
```

清单里 4 条「建议固化的路径」：关班后购物车必须为空、收银改价是否落 `price.changed`、重启后班次/商品/库存/草稿仍在、退货/入库在确认前提示「需管理授权」；「应修的缺口」3 条（组播信标 `SocketException`、同步状态仅内存、缺跨页面主链路）按约定不进回路 PR。

**当前状态：待办。** 缺三件事才能改成「合入」：

1. `E2E / LLM 用户视角` 与 `E2E / Android` 先合入 main（WP-3、WP-5 的产物，本批次随发布阶段落 main）；
2. 在 `e2e/llm-local-20261216` 分支上只改 `apps/pos_app/integration_test/**` 落地勾选的条目，用 `.github/PULL_REQUEST_TEMPLATE/e2e-followup.md` 人工开 PR；
3. `E2E / Android` 通过 + review 合入后，把本行的 PR 链接、评审结论、结论「合入」补齐。

在补齐前，本行不算完整记录；这是本轮唯一缺口，原因是没有 GitHub runner 权限、e2e workflow 尚未上 main，无法在本环境完成「PR → required check → review」三步。
