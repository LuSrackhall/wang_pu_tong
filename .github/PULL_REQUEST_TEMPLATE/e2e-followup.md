## LLM → 固定 E2E 沉淀

> 本模板用于把「LLM 用户视角 E2E」的走查发现固化成固定 E2E（`apps/pos_app/integration_test/**`）。
> 流程见 `docs/e2e.md` 的「LLM → 固定 E2E 回路」一节；逐条记录见 `docs/e2e/loop-records.md`。

### 来源 run（必填）

- LLM 用户视角 E2E run 链接：
- 对应 `report.json` / `e2e-followup-<run_id>.md`：

### 分类（必填，三选一）

- [ ] 新增
- [ ] 修改
- [ ] 删减

### 对应报告段落（必填）

- 报告小节：`## 建议固化的路径` / `## 过期应删的用例` / `## 应修的缺口`
- 条目（title / steps / repro）：

### 改动范围（只允许 integration_test）

- [ ] 只改 `apps/pos_app/integration_test/**`
- 改动文件：
- 新增/修改/删减的旅程：

### 验证

- [ ] `E2E / Android` 通过
- [ ] `docs/e2e/loop-records.md` 已追加一行（日期 | LLM run | 分类 | PR | 评审 | 结论）

### 权限说明

LLM 结论不能直接改主分支：本 PR 由人发起、走 review，`E2E / Android` 为 required check。
