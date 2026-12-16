# Apple（macOS/iOS）与 HarmonyOS 异步 E2E

状态：已配置（workflow_run 异步、非 required、不阻塞）；首次实跑待 GitHub runner。

按 ADR-0005 的平台分层：Android（ubuntu-latest 模拟器）与 Windows 是主门禁（同步、阻塞合并）；Apple（macOS/iOS）与 HarmonyOS 异步跑（workflow_run、按 commit SHA 追踪、非 required、不阻塞）。异步不等于不管。

## 文件

- `.github/workflows/e2e-apple.yml`（名称 `E2E / Apple`）：`macos-latest` 上跑 macOS 桌面与 iOS 模拟器的 integration_test。
- `.github/workflows/e2e-harmonyos.yml`（名称 `E2E / HarmonyOS`）：`ubuntu-latest` 上装 HarmonyOS 命令行工具 + Flutter-OH，跑 HarmonyOS 的 integration_test。

## 触发与追踪

- 触发：`workflow_run`（`E2E / Android` 完成后，branches: [main]）+ `workflow_dispatch`；只在 `E2E / Android` 成功后运行。
- 按 commit SHA 追踪：concurrency 组含 `github.event.workflow_run.head_sha`，`cancel-in-progress: false`；checkout 用 `ref: ${{ github.event.workflow_run.head_sha || github.sha }}`。
- 非 required、不阻塞合并（不进 branch protection）；失败要记录并排期修复（异步不等于不管）。
- 产物：`e2e-apple-<run_id>-<run_attempt>`、`e2e-harmonyos-<run_id>-<run_attempt>`，`e2e-artifacts/**`，14 天。

## 能否跑

待 GitHub runner 首次实跑确认。

## 阻塞点

待首次实跑记录。

## 下一步

按 workflow_run 的 run 记录与 artifact 核对结果，失败按 commit SHA 追踪并排期修复。
