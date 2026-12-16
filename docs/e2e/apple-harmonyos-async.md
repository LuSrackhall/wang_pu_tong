# Apple（macOS/iOS）异步 E2E 与 HarmonyOS 真机验收

状态：Apple 已配置（workflow_run 异步、非 required、不阻塞），首次实跑待 GitHub runner；HarmonyOS 更正为真机验收（2026-12-16）。

按 ADR-0005 的平台分层：Android（ubuntu-latest 模拟器）与 Windows 是主门禁（同步、阻塞合并）；Apple（macOS/iOS）异步跑（workflow_run、按 commit SHA 追踪、非 required、不阻塞）。异步不等于不管。

## Apple（macOS/iOS）异步 E2E

- `.github/workflows/e2e-apple.yml`（名称 `E2E / Apple`）：`macos-latest` 上跑 macOS 桌面与 iOS 模拟器的 integration_test。
- iOS 模拟器不写死设备名：`xcrun simctl list devices available --json` 动态选可用 iPhone 模拟器并 `xcrun simctl boot <UDID>`，`flutter test integration_test -d <UDID>` 用其 UDID（2026-12-16 run 49769200970 写死 `iPhone 16` 报 `Invalid device or device pair: iPhone 16`）。
- 触发：`workflow_run`（`E2E / Android` 完成后，branches: [main]）+ `workflow_dispatch`；只在 `E2E / Android` 成功后运行。
- 按 commit SHA 追踪：concurrency 组含 `github.event.workflow_run.head_sha`，`cancel-in-progress: false`；checkout 用 `ref: ${{ github.event.workflow_run.head_sha || github.sha }}`。
- 非 required、不阻塞合并（不进 branch protection）；失败要记录并排期修复（异步不等于不管）。
- 产物：`e2e-apple-<run_id>-<run_attempt>`，`e2e-artifacts/**`，14 天。

## HarmonyOS：真机验收（不做 GitHub-hosted E2E）

2026-12-16 更正：GitHub-hosted `ubuntu-latest` runner 没有 HarmonyOS 设备/模拟器。

- 原 `.github/workflows/e2e-harmonyos.yml`（名称 `E2E / HarmonyOS`，workflow_run）在 `ubuntu-latest` 装 HarmonyOS 命令行工具 + Flutter-OH 后执行 `flutter test integration_test -d ohos`，2026-12-16 首次实跑（run 49769200765）报 `No supported devices found with name or id matching 'ohos'`；runner 只有 Linux desktop 与 Chrome 设备。该 workflow 已删除，不再随 `E2E / Android` 自动触发，不产生持续失败噪音。
- 原设计预期：HarmonyOS 的平台功能验收按 ADR-0004 的验收计划走**真机验收**（真机运行、扫码、外设），不在 GitHub hosted runner 上跑 UI E2E。
- 可自动化的 HarmonyOS 验证只有构建级：`build-harmony.yml`（`Build HarmonyOS`）在 ubuntu-latest 构建 `ohos-arm64` HAP；构建通过不代表真机可用（见 ADR-0005）。
- 待有自托管 HarmonyOS 真机 runner 时再评估恢复。
