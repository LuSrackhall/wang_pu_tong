---
schema: gc.build.implementation-summary.v1
workflow:
  id: wpt-mwy7v
  formula: do-work
methodology:
  pack: gascity
  name: build-basic
producer:
  formula: do-work
  stage: implement
  attempt: 1
status: approved
trace:
  upstream:
    - path: beads/wpt-7sqjm
      hash: bead:wpt-7sqjm
      ids: [REQ-001, REQ-002, REQ-003]
    - path: apps/pos_app/integration_test/j02_product_catalog_test.dart
      hash: sha256:daf6535431dbee59e4e572a1594addd3d2ef9636011a4e6b065838620c81565b
    - path: worktrees/wpt-7sqjm
      hash: git:2d932b1d33f2a5ef09b5a401eef7186ab91e9f5e
  coverage:
    - id: REQ-001
      status: covered
    - id: REQ-002
      status: covered
    - id: REQ-003
      status: covered
---

# 实现总结：Apple E2E J2 停用步骤滚动露出已停用 Chip（wpt-7sqjm）

| ID | Status |
| --- | --- |
| REQ-001 | covered |
| REQ-002 | covered |
| REQ-003 | covered |

## Summary

Apple E2E（macos）J2「商品建档 → 改价 → 停用」在 main `30dce90` 失败（run 50707792872，job 156471208568）：`j02_product_catalog_test.dart:81` 的 `pumpUntilVisible(find.text('已停用'))` 超时 30s。根因是 #140 包装形态改版后商品详情页 ListView 变长（包装形态卡 + 形态行 + 改价按钮组 + 价格历史），停用步骤点击 `product-toggle-active` 时 `_ensureBuilt` 已把列表滚到下方按钮组，顶部 Card 里的「已停用」Chip 滚出视口/未被懒构建，而 `pumpUntilVisible` 不滚动（默认 skipOffstage=true）。

修复：在 worktree `worktrees/wpt-7sqjm` 从 `origin/main` `f19711f` 新建分支 `fix/wpt-7sqjm-apple-e2e-j2`（未在旧本地 main `fc55836` 上提交），仅修改 `apps/pos_app/integration_test/j02_product_catalog_test.dart` 停用步骤：`pumpUntilVisible(tester, find.text('已停用'))` 改为 `revealFinder(tester, find.text('已停用'))` 后再 `expect`；对「启用商品」按钮同样先 `revealFinder` 再 `expect`。实现提交 `2d932b1d33f2a5ef09b5a401eef7186ab91e9f5e`（1 文件 +2/−1），已 push 并开 PR #143（base main）。

## Intended Behavior

- J2 停用步骤：确认停用弹窗后，`revealFinder(tester, find.text('已停用'))` 通过 `_ensureBuilt` 将顶部 Card 的状态 Chip 滚进视口并等待可见，再断言 `已停用` 与 `启用商品` 各出现一次。
- 仅改动 j02，不触碰 W4 分支（PR #141）正在修改的 j10/j15/j18/j20/j21 与 journey_driver。
- 顺查其它 integration_test 中对商品详情页/长 ListView 非首屏文本的 `pumpUntilVisible` 断言，未发现同类隐患（j02 中 `改价成功` 为 SnackBar 文案，不属长列表）。

## Changed Files

- `apps/pos_app/integration_test/j02_product_catalog_test.dart`（+2/−1）：停用步骤 `pumpUntilVisible(find.text('已停用'))` → `revealFinder(find.text('已停用'))`；新增 `revealFinder(tester, find.text('启用商品'))` 后断言。
- 实现提交：`2d932b1d33f2a5ef09b5a401eef7186ab91e9f5e`（基于 `origin/main` `f19711f6cef1e3ebd1bd368beeb0001e9e0fd7b8`）
- `implementation-summary.md`：本实现总结（`gc.build.implementation-summary.v1`）

## Verification

- 首次验证命令：`cd apps/pos_app && fvm flutter analyze integration_test/j02_product_catalog_test.dart` → PASS（`No issues found!`）。
- `cd apps/pos_app && fvm flutter test` → PASS（`+653 ~1: All tests passed!`）。
- 最终证明命令：`GC_WORK_DIR=/Volumes/SSD980/dsh-safe/wang_pu_tong GC_BEAD_ID=wpt-ttaqp .gc/scripts/checks/build-artifact-valid.sh`（在 launcher rig root `/Volumes/SSD980/dsh-safe/wang_pu_tong` 执行）→ 见下方最终校验结果。

## Remaining Risks

- 本地 macOS 环境未运行 Apple E2E 集成测试（需要 macOS runner 与真实 App 启动）；修复逻辑依赖 `revealFinder`/`_ensureBuilt` 的滚动可见性，需由 PR #143 的 E2E / Apple（macos）CI 跑通验证。
- W4 分支（PR #141）同时修改 j10/j15/j18/j20/j21 与 journey_driver，合入时需注意与 PR #143 的合并顺序；两 PR 改动文件不重叠，预期无冲突。
- 未发现其它 integration_test 同类隐患；如后续 W4 继续加长详情页，其它对详情页非首屏文本的断言需同样先 `revealFinder`。
