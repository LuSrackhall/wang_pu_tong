# ADR-0005: 平台构建分层（Android/Windows 主门禁 + Apple/鸿蒙异步）

- **状态**: Accepted
- **日期**: 2026-12-12
- **决策人**: mayor（用户明确指示：全平台项目，但开发节奏以 Android/Windows 为主，Apple/鸿蒙异步）
- **相关**: `docs/decisions/ADR-0002-release-strategy.md`、`docs/decisions/ADR-0003-ci-first-testing.md`、`docs/ci.md`

## 背景

旺铺通是全平台项目，但研发资源和本地验证能力有限。Android 与 Windows 是首发主平台，必须每次 PR 都过门禁；iOS/macOS 与 HarmonyOS NEXT 的构建链更重、排队更不可控（macOS runner 稀缺、鸿蒙需要华为命令行工具与 SDK）。如果这些平台与主门禁同步阻塞，会拖慢日常开发节奏。

用户明确要求：**不要因为 Apple/鸿蒙构建影响实际开发节奏和效率；Android 和 Windows 通过 CI 与构建后，异步跑 macOS/iOS 和鸿蒙。异步不等于不管，项目仍是全平台项目。**

## 决定

1. **主门禁（同步、阻塞合并）**：`ci.yml` 的 `CI / Ubuntu`（含 Android release 构建）与 `CI / Windows`（含 Windows release 构建）是 `main` 分支保护的 required checks，任何 PR 必须通过才能合并。
2. **异步平台构建（非阻塞）**：
   - `build-apple.yml`：由 `workflow_run` 在 `ci.yml` 成功后启动，构建 iOS（不签名）与 macOS，非 required check。
   - `build-harmony.yml`：由 `workflow_run` 在 `ci.yml` 成功后启动，在 Ubuntu runner 安装华为命令行工具 + CPF-Flutter，构建 `ohos-arm64` HAP，非 required check。
3. **按版本（commit SHA）追踪**：两个异步 workflow 的 concurrency 组都包含 `head_sha`，不因新提交取消旧构建；每次运行天然绑定一个 commit，失败可按版本依次处理，不要求一次修完全部历史版本。
4. **异步不是放弃**：Apple/鸿蒙的构建失败必须记录并在后续迭代中修复；平台功能验收（真机运行、扫码、外设）仍按 ADR-0004 的验收计划执行，不因异步而降低交付标准。
5. **发布渠道**：`edge.yml` 负责 Android APK/AAB 与 Windows 安装包；`attach-platform-artifacts.yml` 在 Apple/鸿蒙异步构建成功后，把 `apple-builds-unsigned-<sha>.zip`、`harmonyos-hap-unsigned-<sha>.zip` 附加到同一 `edge-<YYYYMMDD-HHMM>-<sha>` Release。iOS `.app` 与 HAP 未签名，只能作为开发/QA 产物；待签名、真机验收与商店流程就绪后再进入正式发布。

## 理由

- 保护主开发循环：Android/Windows 的每次提交都必须可信，Apple/鸿蒙不阻塞合并。
- 公开仓库的 GitHub-hosted runners 免费，异步构建不增加直接成本，只消耗排队时间。
- 按 SHA 保留每次构建结果，使问题定位和版本回溯清晰；多版本并行跑时可按顺序处理。
- HarmonyOS 有官方 Linux 命令行工具链（`hvigorw`/`ohpm`/SDK），配合 CPF-Flutter 的 `flutter build hap` 可在 Ubuntu runner 上完成构建级验证，无需真机即可先跑通流水线。

## 后果与风险

- 异步 workflow 可能长期漂移或积累失败版本；需要定期巡检（建议每周查看 `build-apple` / `build-harmony` 最近运行）。
- `build-harmony.yml` 依赖第三方 `ErBWs/setup-ohos` 与 CPF-Flutter 社区工具链；需固定版本并在升级时回归验证。若第三方 action 不可用，退化为手动下载官方命令行工具（需华为账号）或暂缓鸿蒙 CI。
- 构建通过不代表真机可用：HarmonyOS 相机扫码、SQLite FFI、签名与 HAP 安装仍需真机验收。
- 每个 edge Release 会多出 Apple/鸿蒙未签名产物；**用户明确选择不自动删除 edge Release，全部保留**（便于任意版本回溯与回滚；GitHub Releases 无总量/带宽硬限制，主要代价是 Release 页面变长）。若未来存储或页面维护成本明显，再评估清理策略。stable Release 永久保留。
- macOS runner 排队可能较久，但不阻塞任何 PR。

## 验证方式

- PR 只要求 `CI / Ubuntu` 与 `CI / Windows` 通过；`build-apple.yml` 与 `build-harmony.yml` 不出现在 required checks。
- `main` 每次合并后，观察两个异步 workflow 是否针对该 commit SHA 生成运行记录与 artifact。
- HarmonyOS 首次跑通的标准：`build-harmony.yml` 成功产出 `harmonyos-hap` artifact；若失败，作为 spike 任务持续修复，不阻塞主分支合并。
- Apple 维持现有标准：`apple-builds` artifact 包含 iOS `.app`（不签名）与 macOS `.app`。

## 参考

- `docs/ci.md`
- [hvigorw 命令行构建官方文档](https://developer.huawei.com/consumer/cn/doc/doccenter-deveco-studio/ide-hmos-hvigor-commandline)
- [CPF-Flutter/flutter_flutter（GitCode）](https://gitcode.com/CPF-Flutter/flutter_flutter)
- [ErBWs/setup-ohos](https://github.com/ErBWs/setup-ohos)

## 修订记录

- 2026-12-16：GitHub-hosted ubuntu runner 无 HarmonyOS 设备/模拟器，无法运行 HarmonyOS UI E2E（`flutter test integration_test -d ohos` 必报 `No supported devices found with name or id matching 'ohos'`，run 49769200765）。原 `e2e-harmonyos.yml` 已删除；HarmonyOS 的 UI 验收按 ADR-0004 的验收计划走真机验收，`build-harmony.yml` 的构建级验证不变。
