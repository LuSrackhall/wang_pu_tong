---
schema: gc.build.implementation-summary.v1
workflow:
  id: wpt-g6roo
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
    - path: beads/wpt-bnet2
      hash: bead:wpt-bnet2
      ids: [REQ-001, REQ-002, REQ-003]
    - path: apps/pos_app/integration_test/helpers/e2e_harness.dart
      hash: sha256:f46088ec82c5b6ffb8b220f0ac26279a2f96709842ac89c42ee65b5ee4f80d86
    - path: worktrees/wpt-bnet2
      hash: git:8f401e3c68e537251417026c0d34ba3d8e4fcc2d
  coverage:
    - id: REQ-001
      status: covered
    - id: REQ-002
      status: covered
    - id: REQ-003
      status: covered
---

# 实现总结：E2E / Apple (ios) J8 反馈页启动后卡死 300s（wpt-bnet2）

| ID | Status |
| --- | --- |
| REQ-001 | covered |
| REQ-002 | covered |
| REQ-003 | covered |

## Summary

E2E / Apple (ios) 在 main c3b4240 连续 3 次失败（run 50736818229，首次 job 156562823216、重跑 156575881468、再重跑 156590349234）：J1–J7 全过，j08_feedback_test.dart 打印「00:00 +0: J8 反馈页 → 反馈历史」与「[..] INFO 应用启动」后 300s 无输出，被 e2e-watchdog.sh 以 300s 静默阈值终止（exit 124）；同 run 的 macos 均 success，2bfc3f8 上 j08 31s 通过。

根因：c3b4240 在 e2e_harness 的 `_ensureBuilt` 新增 `_isHitTestable` 中心点命中校验。j08 第 5 步 `revealByKey('feedback-package-preview-text')` 的 SelectableText 展开后 RenderBox 314x850（topLeft (44,118)，视口 402x874）；iOS 软键盘弹出后滚动视口被压缩，其中心点 (201,543) 不命中（hit=false），`_ensureBuilt` 的 300 次循环每轮还做 pump/ensureVisible/pumpAndSettle（约 1.3s/轮），300s 内无输出即被 watchdog 终止。该调用只是 reveal 断言前准备（`tester.widget<SelectableText>`），不点击。

修复：`_ensureBuilt` 增加 `requireHitTest` 参数（默认 true），仅 `revealFinder`/`revealByKey` 传 `requireHitTest: false`（reveal 只做可见性准备，不要求中心可点）；`tapByKey`/`tapByText`/`enterText` 仍走中心命中校验，保留 Android J20 的防误点保护。实现提交 `8f401e3c68e537251417026c0d34ba3d8e4fcc2d`（基于 origin/main c3b4240）。

## Intended Behavior

- `revealFinder` / `revealByKey`：只要求 finder 已构建并滚入视口，不要求中心点可被指针命中（超长 SelectableText 等也能完成可见性准备）。
- `tapByKey` / `tapByText` / `enterText` / `enterTextByKey`：行为不变，仍要求 `_isHitTestable` 中心点命中后才点击/输入。
- iOS J8 恢复 2bfc3f8 时的通过路径；Android J20 的 AppBar 遮挡误点防护不回退。
- 仅改 e2e_harness，不改业务代码与其他测试。

## Changed Files

- `apps/pos_app/integration_test/helpers/e2e_harness.dart`（+18/−4）：`_ensureBuilt` 增加 `requireHitTest`（默认 true）参数及条件；`revealFinder` / `revealByKey` 传 `requireHitTest: false`；补注释说明 iOS 软键盘缩小视口后长文本中心点被裁、中心命中校验空转 300s。
- 实现提交：`8f401e3c68e537251417026c0d34ba3d8e4fcc2d`（基于 `origin/main` `c3b42400fdca1786af9fd9d602c6465ae0c518cd`）
- `implementation-summary.md`：本实现总结（`gc.build.implementation-summary.v1`）

## Verification

- 首次验证命令：`cd apps/pos_app && fvm flutter analyze integration_test/helpers/e2e_harness.dart` → PASS（`No issues found!`）。
- `cd apps/pos_app && fvm dart format --output=none --set-exit-if-changed integration_test/helpers/e2e_harness.dart` → PASS（`Formatted 1 file (0 changed)`）。
- 最终证明命令：`cd /Volumes/SSD980/dsh-safe/wang_pu_tong && GC_BEAD_ID=wpt-86esi .gc/scripts/checks/build-artifact-valid.sh` → PASS（`build artifact valid: schema=gc.build.implementation-summary.v1`）。
- E2E / Apple（ios）固定 E2E 由 PR 的 GitHub Actions 公共 runner 验证（本地验证已按要求停止）。

## Remaining Risks

- 尚未在 GitHub Actions 的 E2E / Apple（ios）job 上实跑确认；待 PR 的 E2E / Apple 工作流验证。
- reveal 放宽中心命中校验后，若目标被遮挡 reveal 也会通过——它只用于断言前定位、不执行点击；所有点击/输入路径仍走中心命中校验。
- `_ensureBuilt` 的 300 次循环实际耗时取决于每轮 pumpAndSettle 时长，若再遇 hit=false 空转仍可能先触发 watchdog 300s；本次未加墙钟总时限，避免扩大改动。
