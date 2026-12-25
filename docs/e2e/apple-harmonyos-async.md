# Apple（macOS/iOS）异步 E2E 与 HarmonyOS 真机验收

状态：Apple 已配置（workflow_run 异步、非 required、不阻塞），2026-12-16 首次实跑（run 49769200970）暴露的 macOS/iOS 问题已修复；HarmonyOS 更正为真机验收（2026-12-16）。

按 ADR-0005 的平台分层：Android（ubuntu-latest 模拟器）与 Windows 是主门禁（同步、阻塞合并）；Apple（macOS/iOS）异步跑（workflow_run、按 commit SHA 追踪、非 required、不阻塞）。异步不等于不管。

## Apple（macOS/iOS）异步 E2E

- `.github/workflows/e2e-apple.yml`（名称 `E2E / Apple`）：`macos-latest` 上跑 macOS 桌面与 iOS 模拟器的 integration_test；matrix 为 macOS（1/1）+ iOS 2 个分片（`ios-1`/`ios-2`），job 名为 `E2E / Apple (macos)`、`E2E / Apple (ios-1)`、`E2E / Apple (ios-2)`。
- iOS 模拟器不写死设备名：`xcrun simctl list devices available --json` 动态选可用 iPhone 模拟器并 `xcrun simctl boot <UDID>`，`flutter test integration_test -d <UDID>` 用其 UDID（2026-12-16 run 49769200970 写死 `iPhone 16` 报 `Invalid device or device pair: iPhone 16`）；每个 iOS 分片 job 各自 boot 自己的模拟器。
- macOS 首轮实跑（2026-12-16 run 49769200970 job 153323324307，exit 124）三项已修复：`Failed to foreground app; open returned 1` 是 flutter/flutter#176850（macOS 26 的 `open` 竞态）已知告警，仅打印、j03 照常 `00:31 +1` 通过，不是 GUI 限制；`E2E 截图失败 ... PathAccessException: Creation failed ... Operation not permitted, errno = 1` 是 macOS App Sandbox 拦写 `E2E_ARTIFACT_DIR`，截图改写应用容器 `getApplicationSupportDirectory()/e2e-artifacts/screenshots` 并由 `tools/ci/e2e-apple-run.sh` 拷回；j06 的 `Error waiting for a debug connection ... Unable to start the app on the device` 是多文件 desktop 的 flutter/flutter#135673（同 Windows），改 `tools/ci/e2e-apple-run.sh` 逐文件跑。
- 2026-12-17 run 49940029053（main f66266d）首次真正运行双失败已修复：macOS J5 的 `stock-submit-button` 在 800×600 窗口的 ListView 懒构建区外（pumpUntilVisible 30 秒超时）→ j05 改用 revealByKey 滚动扫描；iOS 的 mobile_scanner 6.0.11 podspec 把 arm64 从 iphonesimulator 的 EXCLUDED_ARCHS 排除，Apple Silicon 模拟器报 Module 'mobile_scanner' not found → 升级 mobile_scanner 7.5.1（Vision API）并适配 errorBuilder 新签名。
- 2026-12-17 复跑 49958197609 暴露的 macOS J7：`MdnsPeerDiscoveryService._announceNow` 的 `RawDatagramSocket.send` SocketException 由 dart:io 经 microtask 从 socket 流异步上报（try/catch 捕不到）→ `socket.listen` 增 onError 静默降级为仅 mDNS。
- 2026-12-17 复跑 49963576342：macOS 全绿；iOS 又在 Xcode build done 后 300s 无输出（flutter/flutter#181771 的 flutter_tools iOS 模拟器 log stream 竞态）→ e2e-apple 的 Flutter 固定版本从 3.41.9 升到含 #193142 修复的 3.51.0-0.3.pre。
- 3.51.0-0.3.pre 默认启用 Swift Package Manager，与现有 CocoaPods Podfile 冲突（`The sandbox is not in sync with the Podfile.lock`）→ e2e-apple 在 Install dependencies 后 `flutter config --no-enable-swift-package-manager` 关闭 SPM 继续走 CocoaPods。
- 执行：`tools/ci/e2e-apple-run.sh` 逐文件 `flutter test <file> -d "$E2E_DEVICE" --reporter expanded`（macOS 桌面同 flutter/flutter#135673）；`E2E_SHARD_INDEX`/`E2E_SHARD_COUNT` 按文件轮转分片（默认 0/1 不分片）。
- 分片与预算：iOS 逐文件 Xcode build 每文件 25–45s，2026-12-23 补 J22–J26 后 26 个文件累计 >45 分钟（run 51411462594 及此前多个 run 在 j19/j21 处被 45 分钟超时/2700s watchdog 杀掉）→ iOS 按文件轮转拆 2 个分片 job 并行（`ios-1`/`ios-2`，各约 13 个文件），macOS 保持 1 个 job；预算上调为 job `timeout-minutes: 105` / `Run Apple E2E` step `timeout-minutes: 88` / `tools/ci/e2e-watchdog.sh` 总 4800s（静默 300s / 失败标记即杀不变；2026-12-25 补 J27 后再次上调）。新增用例由分片自动均衡。
- 触发：`workflow_run`（`E2E / Android` 完成后，branches: [main]）+ `workflow_dispatch`；只在 `E2E / Android` 成功后运行。
- 按 commit SHA 追踪：concurrency 组含 `github.event.workflow_run.head_sha`，`cancel-in-progress: false`；checkout 用 `ref: ${{ github.event.workflow_run.head_sha || github.sha }}`。
- macOS `macos-latest` runner 容量紧张时，`E2E / Apple (macos)` job 会 15 分钟未获取 runner 被 cancelled（`runner_id=0`、无 step 运行，与 `Build Apple` 同因、非代码回归）：按既有约定对同一 run 反复 `gh run rerun <run-id> --failed` 直到获得 runner 并成功，不修改 workflow。
- 非 required、不阻塞合并（不进 branch protection）；失败要记录并排期修复（异步不等于不管）。
- 产物：`e2e-apple-<run_id>-<run_attempt>-<shard>`（`<shard>` 为 `macos`/`ios-1`/`ios-2`），`e2e-artifacts/**`，14 天。

## HarmonyOS：真机验收（不做 GitHub-hosted E2E）

2026-12-16 更正：GitHub-hosted `ubuntu-latest` runner 没有 HarmonyOS 设备/模拟器。

- 原 `.github/workflows/e2e-harmonyos.yml`（名称 `E2E / HarmonyOS`，workflow_run）在 `ubuntu-latest` 装 HarmonyOS 命令行工具 + Flutter-OH 后执行 `flutter test integration_test -d ohos`，2026-12-16 首次实跑（run 49769200765）报 `No supported devices found with name or id matching 'ohos'`；runner 只有 Linux desktop 与 Chrome 设备。该 workflow 已删除，不再随 `E2E / Android` 自动触发，不产生持续失败噪音。
- 原设计预期：HarmonyOS 的平台功能验收按 ADR-0004 的验收计划走**真机验收**（真机运行、扫码、外设），不在 GitHub hosted runner 上跑 UI E2E。
- 可自动化的 HarmonyOS 验证只有构建级：`build-harmony.yml`（`Build HarmonyOS`）在 ubuntu-latest 构建 `ohos-arm64` HAP；构建通过不代表真机可用（见 ADR-0005）。
- 待有自托管 HarmonyOS 真机 runner 时再评估恢复。
