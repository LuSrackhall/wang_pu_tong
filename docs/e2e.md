# E2E 体系

本文是旺铺通 E2E 体系的唯一说明：两层 E2E 的定位、架构、workflow 的触发/权限/超时、artifact 命名与保留期、失败复现步骤、新增固定用例步骤，以及「未验证清单」。

## 两层 E2E 定位

- **固定 E2E（deterministic，门禁）**：固定脚本、可重复的端到端回归，覆盖核心用户旅程；`E2E / Android` 与 `E2E / Windows` 是 main 分支保护的 required status checks。套件位于 `apps/pos_app/integration_test/`，用 Flutter `integration_test` 驱动真实 App + 真实存储（真实 on-device SQLite 账本），不使用 mock。
- **LLM 用户视角 E2E（探索式）**：在 runner 里用 Claude Code CLI（`claude -p`，首选）/ Codex CLI（`codex exec`）作为 agent，自己通过 Bash/Read 读界面语义树 + 截图，自主决定每一步点击/输入，站在用户角度走完整流程；不是固定脚本回放，不在 Dart 里自写 LLM 调度循环。产出轨迹 + 截图 + 报告 artifact，可审计。`E2E / LLM 用户视角` 非必需检查。**平台范围**：LLM 用户视角 E2E 只覆盖移动端 Android（移动端主平台代表）与桌面端 Windows（桌面端主平台代表），每个形态只保留一个主平台代表；Apple（macOS/iOS）、HarmonyOS 不做 LLM 用户视角 E2E（LLM 走查按 token 计费、成本高）。固定 E2E 全平台覆盖不变（Android/Windows 主门禁 + Apple 异步 + HarmonyOS 真机，平台分层沿用 ADR-0005）；LLM 用户视角 E2E 报告交回城市后的 triage 判定仍按全平台覆盖去落。「设计/体验质疑」的固定定义：LLM 用户视角 E2E 报告对流程设计或体验的质疑，落在 `design_questions` 字段与 `## 设计/体验质疑` 固定小节；全链路：report → file_issue → triage → loop-records。
- **LLM 用户视角 E2E 报告 → 城市 triage**：LLM 用户视角 E2E 只负责「把问题说清楚」：report.md / report.json 记录现象、步骤、证据、复现，报告交回城市（Gas City）；报告交回后走 GitHub Issue 入口：逐条建 GitHub Issue（`tools/e2e_llm/file_issue.dart` 或 `.github/ISSUE_TEMPLATE/llm_user_perspective.yml`；标题 `[LLM 用户视角] ...`；正文六要素；两个标签）→ 用 `github-issue-triage` + [llm-issue-triage-rubric.md](./e2e/llm-issue-triage-rubric.md) 分诊 → 按固定词表映射处理 → 关闭前必须评论解释 → 判定与后续记入 [loop-records.md](./e2e/loop-records.md)。
- **平台分层（沿用 ADR-0005）**：Android（ubuntu-latest 模拟器）和 Windows 是主门禁（同步、阻塞合并）；Apple（macOS/iOS）异步跑（workflow_run、按 commit SHA 追踪、非 required、不阻塞）。HarmonyOS 无 GitHub-hosted 设备/模拟器，不做 GitHub-hosted E2E，平台功能验收按 ADR-0004 走真机验收。异步不等于不管。
- 所有自动化 E2E 只在 GitHub hosted runner 上运行，不依赖本机（HarmonyOS 的 UI 验收按 ADR-0004 真机验收，不在 CI 中）。

## 架构与目录契约

| 路径 | 作用 |
| --- | --- |
| `.github/workflows/e2e-android.yml` | 固定 E2E 主门禁 workflow（名称 `E2E / Android`） |
| `.github/workflows/e2e-windows.yml` | 固定 E2E 主门禁 workflow（名称 `E2E / Windows`） |
| `.github/workflows/e2e-apple.yml` | Apple（macOS/iOS）异步 E2E workflow（名称 `E2E / Apple`，workflow_run，非 required） |
| `.github/workflows/e2e-llm.yml` | LLM 用户视角 E2E workflow（名称 `E2E / LLM 用户视角`） |
| `.github/actions/e2e-android-env/action.yml` | Android 模拟器公共环境 composite action（Android 两条 workflow 共用） |
| `apps/pos_app/integration_test/` | 固定 E2E 套件：J1~J28 旅程 + helpers + README |
| `tools/e2e_llm/` | LLM 用户视角 E2E 的 CLI 编排与底层工具（run_e2e.dart 编排 CLI、e2e_tool.dart 供 CLI 调用的 observe/act、vm_service_client.dart、semantics.dart、prompt.dart、report_writer.dart、followup.dart、goals/）；含 Windows 适配（Widget Inspector 截图、平台化 prompt、`--device windows`） |
| `tools/ci/e2e-watchdog.sh` | 固定 E2E `flutter test` 的输出看门狗：总时限/静默/失败标记即 kill 并非零退出 |
| `tools/ci/e2e-android-run.sh` | `E2E / Android` 的 emulator-runner script 入口（单脚本执行，规避 action 逐行 `sh -c` 不保留 `cd`） |
| `tools/ci/e2e-llm-run.sh` | `E2E / LLM 用户视角` 的 emulator-runner script 入口：建 `e2e-artifacts/llm/<run_id>/logs` 并调 `tools/e2e_llm/run_e2e.dart`（单脚本执行，规避 action 逐行 `sh -c` 不保留变量） |
| `tools/ci/e2e-llm-windows-run.sh` | `E2E / LLM 用户视角（Windows）` 的 Windows 执行入口：建 `e2e-artifacts/llm/<run_id>/logs` 并调 `tools/e2e_llm/run_e2e.dart --device windows`（与 `e2e-llm-run.sh` 同构） |
| `tools/ci/e2e-llm-check-config.sh` | `E2E / LLM 用户视角` 的模型配置预检：缺 `LLM_E2E_API_KEY` / `LLM_E2E_BASE_URL` / `LLM_E2E_MODEL` 时 fail-fast 并指明缺项（不打印值） |
| `tools/ci/e2e-windows-run.sh` | `E2E / Windows` 的桌面执行脚本：逐文件 `flutter test <file> -d windows`（绕开 flutter/flutter#135673 多文件 desktop 启动失败） |
| `tools/ci/e2e-apple-run.sh` | `E2E / Apple` 的 Apple 执行脚本：逐文件 `flutter test <file> -d $E2E_DEVICE`（macOS 同 flutter/flutter#135673），支持 `E2E_SHARD_INDEX`/`E2E_SHARD_COUNT` 按文件轮转分片（iOS 2 片），并从应用容器拷回 macOS/iOS 截图 |
| `.github/PULL_REQUEST_TEMPLATE/e2e-followup.md` | LLM 用户视角 E2E 报告的 triage 记录模板 |
| `docs/e2e/loop-records.md` | LLM 用户视角 E2E triage 记录表 |
| `.github/ISSUE_TEMPLATE/llm_user_perspective.yml` | LLM 用户视角 E2E 发现的 GitHub Issue 模板 |
| `tools/e2e_llm/file_issue.dart` | 从 LLM 用户视角 E2E 的 report.json 逐条创建 GitHub Issue 的脚本 |
| `docs/e2e/llm-issue-triage-rubric.md` | LLM 用户视角 E2E 的 github-issue-triage 分诊规则 |
| `docs/e2e/apple-harmonyos-async.md` | Apple（macOS/iOS）异步 E2E 与 HarmonyOS 真机验收说明 |

公共环境 action（`.github/actions/e2e-android-env/action.yml`）集中定义 Android 模拟器公共环境：`actions/setup-java@v4`（temurin 17）、按 `.fvmrc` 读取 Flutter 版本并 `subosito/flutter-action@v2`、`flutter pub get`、KVM udev 规则（`/etc/udev/rules.d/99-kvm4all.rules`）。模拟器参数统一为 `api-level: 34`、`arch: x86_64`、`target: google_apis`、`profile: pixel_6`、`emulator-options: -no-window -gpu swiftshader_indirect -no-snapshot -noaudio -no-boot-anim`；两条 workflow 复用同一套参数，不各自重复定义。

## E2E / Android（固定 E2E 主门禁）

- 文件：`.github/workflows/e2e-android.yml`；工作流名称与 job 名称：`E2E / Android`。
- 触发：`pull_request`（branches: [main]）、`push`（branches: [main]）、`workflow_dispatch`。
- 权限：`permissions: contents: read`（顶层）。
- 超时：job `timeout-minutes: 70`；`Run E2E tests on Android emulator` step `timeout-minutes: 60`（`tools/ci/e2e-watchdog.sh`：总 3000s / 静默 300s / 失败标记即杀 → 退出 124；第二批新增 J13/J14 后原 15 分钟不够，2026-12-19 上调；补 J24/J25/J26 后 1500s 不够，2026-12-23 上调；补 J27 后 2400s 不够，2026-12-25 上调；补 J28 后 2027-01-01 按三平台各 +300s 上调）。预算门禁判据：watchdog 剩余预算 <10%（Android <300s）或退出码 124 即需按同口径追加预算；首次 J28 CI 实测耗时与阈值判定待首跑回填。
- 并发：concurrency group 按 PR number 或 ref 隔离，`cancel-in-progress: true`。
- 运行环境：`ubuntu-latest` + 开启 KVM + `reactivecircus/android-emulator-runner@v2`（api-level 34、arch x86_64、target google_apis、profile pixel_6）。
- 步骤：`actions/checkout@v4` → `./.github/actions/e2e-android-env` → `reactivecircus/android-emulator-runner@v2` → `actions/upload-artifact@v4`（`if: always()`）。
- 执行：emulator-runner 的 `script` 入口是 `tools/ci/e2e-android-run.sh`：在 `apps/pos_app` 下 `flutter test integration_test --reporter expanded`（`tools/ci/e2e-watchdog.sh` 包裹，输出 `e2e-artifacts/android-e2e.log`）。
- PR 不设 path filter，全量 PR 触发，保证 required check 每次上报、不会 pending。
- 把 `E2E / Android` 加入 main 分支保护的 required status checks（与 `CI / Ubuntu`、`CI / Windows` 并列）。
- 独立 workflow：不修改 `.github/workflows/ci.yml`，不改变既有 CI 的触发与节奏，不降低现有 CI 门禁。

## E2E / Windows（固定 E2E 主门禁）

- 文件：`.github/workflows/e2e-windows.yml`；工作流名称与 job 名称：`E2E / Windows`。
- 触发：`pull_request`（branches: [main]）、`push`（branches: [main]）、`workflow_dispatch`。
- 权限：`permissions: contents: read`（顶层）。
- 超时：job `timeout-minutes: 55`；`Run E2E tests on Windows` step `timeout-minutes: 43`（`tools/ci/e2e-watchdog.sh`：总 2100s / 静默 300s / 失败标记即杀 → 退出 124；新增 J19 后原 15 分钟不够，2026-12-20 上调；补 J27 后 1500s 不够，2026-12-25 上调；补 J28 后 2027-01-01 按三平台各 +300s 上调）。预算门禁判据：watchdog 剩余预算 <10%（Windows <210s）或退出码 124 即需按同口径追加预算；首次 J28 CI 实测耗时与阈值判定待首跑回填。
- 并发：concurrency group 按 PR number 或 ref 隔离，`cancel-in-progress: true`。
- 运行环境：`windows-latest` + Flutter 桌面工具链（`flutter config --enable-windows-desktop`）→ `tools/ci/e2e-windows-run.sh` 逐文件 `flutter test <file> -d windows --reporter expanded`（flutter/flutter#135673：desktop 一次跑多个 integration_test 文件从第二个起 `Unable to start the app on the device`，必须逐文件单独调用）。
- 与 `E2E / Android` 同为主门禁：全量 PR 触发（不设 path filter）、required check、失败阻止合并；不得 `continue-on-error`。
- 执行：`tools/ci/e2e-windows-run.sh` 逐文件 `flutter test <file> -d windows --reporter expanded`，经 `tools/ci/e2e-watchdog.sh` 包裹，输出 `e2e-artifacts/windows-e2e.log`；`actions/upload-artifact@v4`（`if: always()`）上传 `e2e-artifacts/**`（保留 14 天）。
- 独立 workflow：不修改 `.github/workflows/ci.yml`，不改变既有 CI 的触发与节奏。

## Apple（macOS/iOS）异步 E2E（非 required、不阻塞）

- 文件：`.github/workflows/e2e-apple.yml`（名称 `E2E / Apple`）。
- 触发：`workflow_run`（`E2E / Android` 完成后、branches: [main]）+ `workflow_dispatch`；只在 `E2E / Android` 成功后运行。
- 按 commit SHA 追踪：`concurrency.group` 含 `github.event.workflow_run.head_sha`，`cancel-in-progress: false`；checkout 用 `ref: ${{ github.event.workflow_run.head_sha || github.sha }}`。
- 非 required、不阻塞合并；异步不等于不管：失败要记录并排期修复。
- Apple：`macos-latest`，`flutter config --enable-macos-desktop`，macOS 桌面 + iOS 模拟器 integration_test；matrix 为 macOS 1 个 job + iOS 2 个分片 job（`shard_name`：`macos`/`ios-1`/`ios-2`，job 名 `E2E / Apple (<shard>)`）。
- iOS 模拟器不写死设备名：`xcrun simctl list devices available --json` 动态选可用 iPhone 模拟器并 `xcrun simctl boot <UDID>`，`flutter test integration_test -d <UDID>` 用其 UDID（2026-12-16 run 49769200970 写死 `iPhone 16` 报 `Invalid device or device pair: iPhone 16`）；iOS 分片各自在独立 runner 上按同样方式选并 boot 模拟器。
- 执行：`tools/ci/e2e-apple-run.sh` 逐文件 `flutter test <file> -d "$E2E_DEVICE" --reporter expanded`（macOS 桌面同 flutter/flutter#135673：多文件一次跑从第二个文件起 `Unable to start the app on the device`，必须逐文件单独调用）；`E2E_SHARD_INDEX`/`E2E_SHARD_COUNT` 按文件轮转分片（CI 的 iOS 为 0/2、1/2 两片，macOS 0/1）。
- macOS 的 App Sandbox 写不了 `E2E_ARTIFACT_DIR`（`PathAccessException ... Operation not permitted, errno = 1`）：macOS 截图改写入 `getApplicationSupportDirectory()/e2e-artifacts/screenshots/<journey>/<NN>.png` 应用容器，由 `e2e-apple-run.sh` 拷回 `e2e-artifacts/screenshots/**`；iOS 模拟器从 `xcrun simctl get_app_container <UDID> dev.wangputong.posApp data` 的 `Library/Application Support/e2e-artifacts/screenshots` 拷回。
- `Failed to foreground app; open returned 1` 是 flutter/flutter#176850（macOS 26 的 `open` 竞态）的已知告警，不是失败原因：同 run 的 j03 照常 00:31 +1 通过（macOS runner 有 GUI，不是 GUI 限制）。
- 2026-12-17 run 49940029053（main f66266d）首次真正运行双失败已修复：macOS J5 的 `stock-submit-button` 在 800×600 窗口的 ListView 懒构建区外（pumpUntilVisible 30 秒超时）→ j05 改用 revealByKey 滚动扫描；iOS 的 mobile_scanner 6.0.11 podspec 把 arm64 从 iphonesimulator 的 EXCLUDED_ARCHS 排除，Apple Silicon 模拟器报 Module 'mobile_scanner' not found → 升级 mobile_scanner 7.5.1（Vision API）并适配 errorBuilder 新签名。
- 2026-12-17 复跑 49958197609 暴露的 macOS J7：`MdnsPeerDiscoveryService._announceNow` 的 `RawDatagramSocket.send` SocketException 由 dart:io 经 microtask 从 socket 流异步上报（try/catch 捕不到）→ `socket.listen` 增 onError 静默降级为仅 mDNS。
- 2026-12-17 复跑 49963576342：macOS 全绿；iOS 又在 Xcode build done 后 300s 无输出（flutter/flutter#181771 的 flutter_tools iOS 模拟器 log stream 竞态）→ e2e-apple 的 Flutter 固定版本从 3.41.9 升到含 #193142 修复的 3.51.0-0.3.pre。
- 3.51.0-0.3.pre 默认启用 Swift Package Manager，与现有 CocoaPods Podfile 冲突（`The sandbox is not in sync with the Podfile.lock`）→ e2e-apple 在 Install dependencies 后 `flutter config --no-enable-swift-package-manager` 关闭 SPM 继续走 CocoaPods。
- 超时：job `timeout-minutes: 110`；`Run Apple E2E` step `timeout-minutes: 93`（`tools/ci/e2e-watchdog.sh`：总 5100s / 静默 300s / 失败标记即杀 → 退出 124）；逐文件重跑 9 个文件累计超原 15 分钟（run 49960844875 到 j08 耗尽 900s），且 iOS 30 分钟只跑到 j09 build（run 49971083652），2026-12-17 两次上调；2026-12-23 补 J22–J26 后 iOS 26 个文件累计超 45 分钟（run 51411462594 j01–j18 全过、j19 build 后被杀）→ iOS 拆 2 个分片 + 预算上调；补 J27 后 2026-12-25 按内外层预算对齐上调（4800 300 / step 88 / job 105）；补 J28 后 2027-01-01 按三平台各 +300s 上调（5100 300 / step 93 / job 110，iOS 按命中 J28 的分片口径受益）。预算门禁判据：watchdog 剩余预算 <10%（Apple <510s）或退出码 124 即需按同口径追加预算；首次 J28 CI 实测耗时与阈值判定待首跑回填。
- 产物：`e2e-apple-<run_id>-<run_attempt>-<shard>`（`<shard>` 为 `macos`/`ios-1`/`ios-2`），`e2e-artifacts/**`，14 天。

## HarmonyOS（真机验收，不做 GitHub-hosted E2E）

2026-12-16 更正：GitHub-hosted `ubuntu-latest` runner 没有 HarmonyOS 设备/模拟器，`flutter test integration_test -d ohos` 必报 `No supported devices found with name or id matching 'ohos'`（run 49769200765）。原 `.github/workflows/e2e-harmonyos.yml` 已删除，不再随 `E2E / Android` 触发，不再产生持续失败噪音。

- 原设计预期：HarmonyOS 的平台功能验收按 ADR-0004 的验收计划走**真机验收**（真机运行、扫码、外设），不在 GitHub hosted runner 上跑 UI E2E。
- 可自动化的 HarmonyOS 验证只有构建级：`build-harmony.yml`（`Build HarmonyOS`）在 ubuntu-latest 构建 `ohos-arm64` HAP；构建通过不代表真机可用（见 ADR-0005）。
- 详见 [apple-harmonyos-async.md](./e2e/apple-harmonyos-async.md)。

固定 E2E 套件位于 `apps/pos_app/integration_test/`，核心用户旅程：

| 旅程 | 测试文件 | 内容 |
| --- | --- | --- |
| J1 | `j01_first_launch_store_test.dart` | 首次启动 → 设置页创建店铺 → 店铺身份展示 |
| J2 | `j02_product_catalog_test.dart` | 商品建档（手输条码、分类、单位、初始价）→ 改价 → 停用 |
| J3 | `j03_checkout_test.dart` | 收银：加购 → 改数量 → 改价 → 挂单 → 取单 → 结账 → 支付成功 |
| J4 | `j04_returns_test.dart` | 按原单退货 → 原因 → 确认 |
| J5 | `j05_stock_test.dart` | 入库 → 出库 → 盘点 |
| J6 | `j06_shift_report_test.dart` | 班次开班/交接/日结 → 报表 |
| J7 | `j07_pairing_sync_test.dart` | 设置 → 配对/同步状态 |
| J8 | `j08_feedback_test.dart` | 反馈页 → 反馈历史；J8b 反馈草稿：文字/图片缓存副本落盘与切页恢复 → 挂起/新建/继续编辑互不覆盖 → 成功分享默认不保留后草稿与附件删除、我的反馈历史保留 |
| J9 | `j09_barcode_sample_test.dart` | 模拟条码样本在扫描结果入口注入 → 条码加购 → 结账（摄像头真扫码不作为验收项） |
| J10 | `j10_first_shift_test.dart` | 首次开班（收银页入口）：无班次提示 → 开班弹窗 → 当前班次信息与关班 |
| J11 | `j11_settings_shift_test.dart` | 设置 → 班次管理：当前班次卡片与历史班次列表 |
| J12 | `j12_reports_shift_test.dart` | 报表 → 班结：进行中当前班次卡片完整字段（班次 UUID、操作员、开班现金、应有现金、实收现金、现金差异、申报差异、销售汇总、支付方式汇总） |
| J13 | `j13_host_recovery_picker_test.dart` | 设置 → 备份与恢复 → 换机到新设备：选择备份文件并恢复按钮 → 系统文件选择器入口 → 取消选择后停留本页 / 显示可恢复提示「已取消选择文件」/ 恢复按钮恢复可点 → 再次点击才重新打开选择器 |
| J14 | `j14_backup_host_recovery_test.dart` | 设置 → 备份与恢复 → 换机到新设备：新装空账本不出现 device_id 配置读取错误 → 非主收银机导出禁用提示 → 设为主收银机后导出可点 |
| J15 | `j15_owner_role_empty_ledger_test.dart` | 设置 → 主收银机角色：新装空账本（无 device_id）角色 UI 正常渲染，不出现配置读取错误/重试态 |
| J15 | `j15_offline_cash_sale_flow_test.dart` | 断网现金收银全流程：开班现金 0 → 建品 6901234567890/可乐/3.5 → 条码加购 → 现金结账 ¥3.50 → 日结 3.50/1 收/现金 3.50 → 班结应有现金 3.50 |
| J16 | `j16_unpaired_sync_discrepancy_empty_test.dart` | 未配对设备离线收银 → 底部「报表」Tab → 「同步差异」Tab：「未发现同步差异」空状态与「待同步事件队列」卡片存在、无 seq 缺口条目 |
| J18 | `j18_zero_stock_checkout_test.dart` | 新建商品不填初始库存 → 条码加购 → 收银行显示「库存不足：当前库存 0 件，本单 1 件，请先拆箱」→ 现金结账被拒绝 → 库存页仍 0 瓶、无负库存 |
| J19 | `j19_new_store_first_sale_test.dart` | 新店首单主链路：首次启动提示未开班 → 开班现金 500 → 收银页空购物车点「新建商品」直销档 → 加购数量 2 → 现金结账 ¥7.00（收款流水号）→ 小票明细 → 库存 98 瓶 → 报表日结销售额/净销售 7.00、收银单 1、现金 7.00 |
| J20 | `j20_packaging_cigarette_test.dart` | 拆箱单烟（中华（烟））：库存单位 条/盒/支、可拆配对 条→盒 / 盒→支 → 入库 10 条 → 拆箱单 条→盒 实点 10 → 9 条 / 10 盒 → 拆箱单 盒→支 实点 20 → 9 盒 / 20 支 → 拆箱单流水（拆箱单号、时间、商品、源库存单位、目标库存单位、实点数量、操作人、备注） |
| J21 | `j21_packaging_water_test.dart` | 拆箱单水（娃哈哈（水））：库存单位 箱/瓶、可拆配对 箱→瓶（新增拆箱搭配门控：库存单位 <2 → =2）→ 入库 10 箱 → 拆箱单 箱→瓶 实点 24 → 9 箱 / 24 瓶 → 拆箱单 箱→瓶 实点 0 空箱全损（必填备注）→ 8 箱 / 24 瓶 → 拆箱单流水核对；补库存 Tab「拆箱单」入口当前库存与拆箱单操作人必填项 |
| J22 | `j22_multi_unit_product_test.dart` | 多单位商品：商品 Tab → 新建商品（条码 6900000000011、矿泉水、单位瓶、初始售价 2、初始库存 24）→ 商品详情 → 管理规格 → 添加规格（条码 6900000000028、单位箱、售价 48）→ 列表出现「条码 6900000000028 · 箱」及「售价 ¥48.00」 |
| J23 | `j23_backup_export_share_test.dart` | 设置 → 备份与恢复 → 备份本机数据 →「设置备份密码」输入密码并确认 → 确定 → 断言 backup-success-hint「备份成功」、backup-export-counts「本次备份：商品 1 个 · 订单 0 笔 · 班次 0 个」与 backup-export-result「已备份 N 条记录 / 已保存在本机：…wptbak」→ 点 backup-share「分享/另存」→ share_plus 边界记录型替身收到该文件路径 |
| J24 | `j24_backup_export_import_restore_test.dart` | 设置 → 备份与恢复 → 备份本机数据（设置密码并确认）→「设置备份密码」输入密码并确认 → 确定 → 断言 backup-export-result 与成功提示 →「从备份恢复」→ FileSelectorPlatform 边界记录型替身返回刚导出的 `.wptbak` → 输入同一密码 → 断言 backup-import-report →「最近导入批次」的 backup-batch-<batchId> 卡片出现导入记录 |
| J25 | `j25_backup_empty_state_entry_test.dart` | 设置 → 备份与恢复 → 首次进入空态入口巡检：备份本机数据（标题 + 说明 + 备份本机数据/审计导出（不可恢复）可点）→ 从备份恢复（标题 + 说明 + 从备份恢复可点）→ 换机到新设备可点 → 最近导入批次「还没有导入过备份」与下一步提示 |
| J26 | `j26_backup_range_export_audit_test.dart` | 设置 → 备份与恢复 → 审计导出（不可恢复）（仅审计，不可导入恢复）：点 backup-export-range → 日期范围选择器选区间 → 断言 backup-export-result 与审计提示 → 点 backup-import 尝试导入该文件 → 断言 backup-error 显示拒绝文案且账本不变 |
| J27 | `j27_stock_unit_delete_test.dart` | 规格删除：误建条码商品 → 规格卡「删除」→ 二次确认 → 目录与商品目录不再出现、原条码可重新建档；有流水商品点删除 → 明确拒绝且仍可停用；删除后历史销售单/报表仍可查看、已删目标退货被拒绝 |
| J28 | `j28_product_package_relations_test.dart` | 商品档案包 v2 关联往返：4 商品 → 两条同款组 + 一条拆箱搭配 → 导出 v2 → 清空账本导入 → 校验 groupId 一致、pair 存在、可执行拆箱；前置断言场景（目标侧已手工建档部分同条码商品、默认 existingAction=skip 仍完整重建组与配对、跳过拆箱搭配 warning 为 0）；断言锚定 `product-package-export-result` 与 `product-package-result-report`；三平台替身矩阵与 `resetLedger()` 后文件仍存在、经 `pickImportFile`/`readFile` 读回 |

## E2E / LLM 用户视角（探索式）

- **平台范围**：LLM 用户视角 E2E 只覆盖移动端 Android（移动端主平台）+ 桌面端 Windows（桌面端主平台）；Apple（macOS/iOS）、HarmonyOS 不做 LLM 用户视角 E2E。
- **平台分层**：固定 E2E 全平台覆盖（Android/Windows 主门禁 + Apple 异步 + HarmonyOS 真机，平台分层沿用 ADR-0005），不变。
- **Windows 线**：同 workflow 的并列 job `llm-e2e-windows`（`windows-latest`），与 Android 的 `llm-e2e` job 同构（`workflow_dispatch` + `schedule`、语义树 + 截图 → agent CLI 走查 → 报告 artifact、同款 `max_steps` / `max_minutes` 预算与 `contents: read` 权限）。
- 文件：`.github/workflows/e2e-llm.yml`；工作流名称：`E2E / LLM 用户视角`；job：`llm-e2e`（Android）与 `llm-e2e-windows`（Windows）。
- 触发：`workflow_dispatch`（inputs：`goal` 为可选列表——12 张 goal 卡的 `tools/e2e_llm/goals/<slug>.md` 路径（含 `daily-store-life`、`first-use`）、`max_steps` 默认 30、`max_minutes` 默认 20、`agent_cli` 默认 `claude`）+ `schedule`：`cron: '17 18 * * *'`（UTC，次日 02:17 CST，nightly）。
- goal 轮转：workflow 内置 12 张 goal 卡唯一清单（new-store-first-sale / returns / stock-shift-report / blank-slate-explore / pairing-sync / feedback / barcode-sample / first-shift / backup-restore / offline-checkout / daily-store-life / first-use）；nightly 按 UTC day-of-year % 12 从清单轮转取一张并写 `E2E_GOAL` 到 `$GITHUB_ENV`（非注释），`inputs.goal` 有值时仍优先。
- 权限：`permissions: contents: read`（顶层，不授予写权限）。
- 超时：`timeout-minutes: 45`。
- 并发：concurrency group `e2e-llm-${{ github.ref }}`，`cancel-in-progress: true`。
- agent CLI：`npm install -g @anthropic-ai/claude-code@<固定版本>` 与 `@openai/codex@<固定版本>`（版本固定在 workflow 顶层 `env`）；用非交互模式跑 `claude -p`（首选）或 `codex exec`，由 CLI 自己用 Bash 调 `tools/e2e_llm/e2e_tool.dart` 读语义树/截图、做点击/文本注入。
- 编排：`dart run tools/e2e_llm/run_e2e.dart --goal ... --max-steps ... --max-minutes ... --agent-cli ... --output-dir e2e-artifacts/llm/${{ github.run_id }}`——只负责启动 `flutter run --machine` 拿 VM Service、写 `e2e_tool` 状态文件、调 agent CLI、汇总报告（不自写 LLM 循环）。
- Flutter 版本：e2e-llm 两个 job 显式用 3.49.0-0.1.pre（Android 经 e2e-android-env 的 `flutter-version` / `flutter-channel: beta` 输入，Windows 的 Set up Flutter 直接写版本）——`ext.flutter.accessibility.getSemanticsTree/enableSemantics` 3.49.0-0.1.pre 起才有，`.fvmrc` 的 3.41.9 没有（2026-12-18 run 50244441053 首跑 `-32601 Unknown method "ext.flutter.accessibility.enableSemantics"`）；3.51.0-0.3.pre 的 Gradle 最低 9.3.1 与仓库 8.14 不兼容，3.49.0-0.1.pre 的最低要求（Gradle 8.14 / AGP 8.11.1 / Kotlin 2.2.20）与仓库一致。
- Windows 失败退出：`run_e2e.dart` 的 `FlutterRunSession.stop` 在 Windows 用 `taskkill /T /F` 杀整棵进程树（runInShell 的 cmd 外壳下还有 dart/pos_app 子进程，只 kill 外壳会占住 stdout 管道不退出 → 30 分钟 step 超时）；`main` 收尾 flush 后按 exitCode 主动 `exit`。
- Windows Claude CLI 权限参数：`--allowedTools` 只传一次（多个值：`Bash(dart run tools/e2e_llm/e2e_tool.dart:*)` + `Read` + `Write`，Bash 前缀规则用冒号通配语法）；Windows 的 `runInShell`（cmd.exe）会把含换行/引号的 prompt 之后的参数截掉，prompt 改走 stdin（`claude -p` 无 prompt 参数时从 stdin 读）。
- 执行入口：emulator-runner 的 `script` 以 `bash "$GITHUB_WORKSPACE/tools/ci/e2e-llm-run.sh"` 单行调用 `tools/ci/e2e-llm-run.sh`（action 的 script 每行独立 `sh -c`，多行脚本的变量不跨行保留——上一版 `OUT_DIR=...` 的下一行 `mkdir -p "$OUT_DIR/logs"` 展开成 `mkdir -p /logs` 报 Permission denied）。
- 模型访问：`LLM_E2E_API_KEY` 只从 GitHub Secrets 注入（`${{ secrets.LLM_E2E_API_KEY }}`），`LLM_E2E_BASE_URL` / `LLM_E2E_MODEL` 为 repository vars，运行时映射成 CLI 的 provider 环境变量（Claude：`ANTHROPIC_API_KEY`/`ANTHROPIC_BASE_URL`/`ANTHROPIC_MODEL`；Codex：`OPENAI_API_KEY`/`OPENAI_BASE_URL`/`OPENAI_MODEL`）；任何日志不打印 key。
- 缺配置保护：workflow 在 checkout 后、起模拟器前显式预检 `LLM_E2E_API_KEY`（Secret）、`LLM_E2E_BASE_URL` / `LLM_E2E_MODEL`（Variables），缺任一项立即 `::error` 指明缺项并 exit 1（fail-fast，不静默、不打印值）。
- 预算：默认 `max_steps=30`、`max_minutes=20`；`e2e_tool.dart` 每次 observe/act 前检查，到限立即提示并停写 partial report。
- 观察/动作：`e2e_tool.dart observe` 读语义树（`ext.flutter.accessibility.getSemanticsTree`）+ 截图（Android 用 `adb screencap`，Windows 用 Widget Inspector 服务扩展）；`e2e_tool.dart act <tap|input|scroll|back|wait|done>` 执行单个动作并追加 `trajectory.jsonl`。
- 产物：`trajectory.jsonl`、`screenshots/step-*.png`、`observations/step-*.{json,txt}`、`report.md`、`report.json`、`report.agent.json`（CLI 最终报告）、`logs/`、`run-meta.json`（run_id、sha、model、agent_cli、goal、start/end、steps_used）。
- `report.md` 必须含四节固定标题：`## 建议固化的路径`、`## 过期应删的用例`、`## 应修的缺口`、`## 设计/体验质疑`；`report.json` 同四数组，每项含 title/why/steps/repro。
- 末尾把 report 摘要写入 `$GITHUB_STEP_SUMMARY`（含上述四个固定小节标题）。

### 「设计/体验质疑」固定定义与全链路

「设计/体验质疑」的固定定义：LLM 用户视角 E2E 报告对流程设计或体验的质疑，落在 report.agent.json / report.json 的 `design_questions` 数组（每项 title/why/steps/repro）与 report.md 的 `## 设计/体验质疑` 固定小节；全链路：report → file_issue → triage → loop-records。

`design_questions` 是 report.agent.json / report.json 的数组字段：每项 `{title, why, steps, repro}`；`report.md` 的 `## 设计/体验质疑` 固定小节排在 `## 应修的缺口` 之后，空数组时写「（本次走查未提出）」。

全链路各环节：report（`design_questions` 字段与 `## 设计/体验质疑` 固定小节）→ file_issue（`- 发现类型：设计/体验质疑` 的 GitHub Issue 草稿）→ triage（`docs/e2e/llm-issue-triage-rubric.md` 的第四种发现类型，按 `enhancement｜功能增强` 产品评估）→ loop-records（`docs/e2e/loop-records.md` 的判定记法）。

### 设计/体验结论判定口径

`design_conclusion` 是 report.agent.json / report.json 的顶层对象：`{"verdict": "reasonable|questionable|unreasonable|not_evaluated", "complexity": "simple|acceptable|complex|not_evaluated", "reason": "一句话"}`。`report.md` 的 `- 设计结论：<verdict>（复杂度：<complexity>）` 行同步呈现（有 reason 时附 ` — <reason>`）。

verdict 三档（设计是否合理），按四个维度判定：流程是否需绕路、步骤数是否相称、术语是否易懂、是否有冗余确认。

| verdict | 含义 | 判定阈值 |
| --- | --- | --- |
| `reasonable` | 合理 | 四个维度全部通过：无需绕路、步骤数相称、术语易懂、无冗余确认 |
| `questionable` | 存疑 | 四个维度中有 1 项轻微问题 |
| `unreasonable` | 不合理 | 四个维度中 ≥2 项有问题，或存在强制绕路 |

complexity（是否复杂）：

| complexity | 含义 | 判定阈值 |
| --- | --- | --- |
| `simple` | 简单 | 主流程 ≤5 步，无需切换页面，术语全部易懂 |
| `acceptable` | 可接受 | 主流程 6–10 步，或需 1–2 次页面切换 |
| `complex` | 复杂 | 主流程 >10 步，或需 ≥3 次页面切换，或存在需额外解释的术语 |

枚举之外的字符串一律归为 `not_evaluated`（fromJson 不报错）：verdict 仅接受 `reasonable|questionable|unreasonable|not_evaluated`，complexity 仅接受 `simple|acceptable|complex|not_evaluated`。与 triage 的 priority 衔接：`unreasonable` → 建议 p1/p2，`questionable` → 建议 p2/p3，最终以 github-issue-triage 的 Priority 映射为准。

## LLM 用户视角 E2E 场景卡覆盖（J1–J9）

基线：`apps/pos_app/integration_test/README.md` J1–J9

本节是 J1–J9 场景台账（覆盖矩阵）：覆盖矩阵与场景台账共用这一张表（同文档、同表、同源）。场景卡见上一节「E2E / LLM 用户视角（探索式）」。

| 旅程 | 基线旅程 | 对应场景卡 | 覆盖状态 | 依据 |
| --- | --- | --- | --- | --- |
| J1 | 首次启动 → 设置页创建店铺 → 店铺身份展示 | new-store-first-sale | 部分 | 只写「从首次启动开始，建立自己的店铺」，未写设置页创建店铺与店铺身份展示 |
| J2 | 新建商品 → 商品详情 → 改价 → 停用/启用 | new-store-first-sale | 部分 | 只写「录入至少一件商品，给商品定好价格」，缺新建商品、商品详情、改价、停用/启用 |
| J3 | 加购 → 改数量 → 改价 → 挂单 → 取单 → 结账 → 支付成功 | new-store-first-sale | 部分 | 只写「完成一笔收银并结账成功」，缺加购、改数量、改价、挂单、取单、支付成功 |
| J4 | 结账 → 退货入口 → 选单 → 填写原因/授权人/PIN → 退款成功 → 退货记录 | returns | 部分 | 只写「按原单发起退货，选择原因并确认」，缺结账、退货入口、选单、授权人/PIN、退货记录 |
| J5 | 入库 → 出库 → 盘点 → 商品库存详情与流水 | stock-shift-report | 部分 | 只写「给商品做一次入库、出库和盘点」，缺商品库存详情与流水 |
| J6 | 开班 → 现金销售 → 关班（应有/实收/差异）→ 日结/班结报表 | stock-shift-report | 部分 | 只写「走一次班次（开班、交接/日结）并查看报表」，缺现金销售、关班（应有/实收/差异）、日结/班结报表 |
| J7 | 设备配对页（身份/二维码/配对码校验/空列表）→ 同步状态空状态与跳转 | — | 缺 | 无任何场景卡涉及 |
| J8 | 意见反馈编写（编号/类型/描述/预览/诊断开关）→ 我的反馈空状态 | — | 缺 | 无任何场景卡涉及 |
| J9 | 模拟条码样本在扫描结果入口注入 → 条码加购 → 结账（摄像头真扫码不作为验收项） | — | 缺 | 无任何场景卡涉及 |

判定标准（三条）：
- 已覆盖：某张卡的场景直接、完整覆盖该 J 基线旅程的整条链路；
- 部分：某张卡只覆盖该旅程的一部分环节；
- 缺：没有任何场景卡涉及该旅程（覆盖状态栏写「缺」，不留空）。

备注：`blank-slate-explore.md` 是通用探索卡，不对应任何 J 编号，不进入 J1–J9 覆盖矩阵（保留）；其余 3 张现有卡全部进入矩阵。覆盖状态只允许「已覆盖 / 缺 / 部分」三态。

## 店铺全生命周期场景覆盖矩阵 / 场景台账（阶段 × 模块 × 状态 × 平台）

J1–J9 覆盖矩阵是基线，本表是全生命周期扩展。

全生命周期场景台账（覆盖矩阵）只此一张表（覆盖矩阵与场景台账同表同源）。列固定为：编号 | 阶段 | 模块 | 场景 | 场景卡 | 平台 | 覆盖状态 | 最近 run | 结论 | 缺口来源 | 排期。

| 编号 | 阶段 | 模块 | 场景 | 场景卡 | 平台 | 覆盖状态 | 最近 run | 结论 | 缺口来源 | 排期 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| LC-001 | 起步（新店） | 首次启动 | 首次启动：全新安装首次打开，欢迎引导后进入首页 | new-store-first-sale.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差 | 第 2 批 |
| LC-002 | 起步（新店） | 建店 | 建店：设置页创建店铺，店铺身份展示 | new-store-first-sale.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差 | 第 2 批 |
| LC-003 | 起步（新店） | 首个商品 | 首个商品：新建第一件商品（名称/售价/单位） | new-store-first-sale.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差 | 第 2 批 |
| LC-004 | 起步（新店） | 首笔收银 | 首笔收银：加购 → 结账 → 支付成功 | new-store-first-sale.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差 | 第 3 批 |
| LC-005 | 起步（新店） | 首次开班 | 首次开班：第一次开班并查看班次 | first-shift.md | Android + Windows | 已覆盖 | https://github.com/LuSrackhall/wang_pu_tong/actions/runs/50441755429 | 已跑通 | — | — |
| LC-006 | 起步（新店） | 首次启动 | 首次启动：首次设置管理授权码 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 3 批 |
| LC-007 | 起步（新店） | 建店 | 建店：店名/店铺信息校验 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 3 批 |
| LC-008 | 起步（新店） | 首个商品 | 首个商品：条码/分类/单位/初始库存 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 4 批 |
| LC-009 | 起步（新店） | 首笔收银 | 首笔收银：挂单 → 取单 → 结账 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 4 批 |
| LC-010 | 起步（新店） | 首次开班 | 首次开班：备用金与班次状态 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 4 批 |
| LC-011 | 日常经营 | 进货入库 | 进货入库：入库单录入 → 库存增加 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现；LLM 报告里的「建议固化的路径」 | 第 5 批 |
| LC-012 | 日常经营 | 盘点 | 盘点：盘点录入 → 差异确认 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 5 批 |
| LC-013 | 日常经营 | 改价 | 改价：商品售价修改 → 生效 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 5 批 |
| LC-014 | 日常经营 | 挂单取单 | 挂单 → 取单 → 结账 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 6 批 |
| LC-015 | 日常经营 | 退货 | 按原单退货：选单 → 原因 → 确认 | returns.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差；审计发现；LLM 报告里的「建议固化的路径」 | 第 6 批 |
| LC-016 | 日常经营 | 班次交接 | 班次交接：交班 → 接班 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现；LLM 报告里的「建议固化的路径」 | 第 6 批 |
| LC-017 | 日常经营 | 日结/报表 | 日结 → 报表查看 | stock-shift-report.md | Android + Windows | 部分 | — | 待验证 | 固定 E2E 覆盖差 | 第 7 批 |
| LC-018 | 日常经营 | 备份恢复 | 备份 → 导出 → 恢复 | backup-restore.md | Android + Windows | 已覆盖 | https://github.com/LuSrackhall/wang_pu_tong/actions/runs/50441760721 | 已跑通 | — | — |
| LC-019 | 日常经营 | 进货入库 | 进货入库：多商品/改数量 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 7 批 |
| LC-020 | 日常经营 | 盘点 | 盘点：盘盈盘亏处理 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 7 批 |
| LC-021 | 日常经营 | 改价 | 改价：本单优惠价 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现；LLM 报告里的「建议固化的路径」 | 第 8 批 |
| LC-022 | 日常经营 | 退货 | 退货：退货记录与流水 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 8 批 |
| LC-023 | 日常经营 | 日结/报表 | 日结：差异与汇总 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 8 批 |
| LC-024 | 日常经营 | 备份恢复 | 备份：口令与恢复失败提示 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 9 批 |
| LC-025 | 成长 | 老板/店员角色与权限 | 老板 / 店员角色与权限：角色设置与可见性 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 9 批 |
| LC-026 | 成长 | 员工交接 | 员工交接：交接班记录 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 9 批 |
| LC-027 | 成长 | 多设备配对/同步 | 多设备配对 → 同步状态 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 10 批 |
| LC-028 | 成长 | 数据量增长 | 大量商品/大量流水下使用 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 10 批 |
| LC-029 | 成长 | 断网 | 断网收银 → 恢复 | offline-checkout.md | Android + Windows | 已覆盖 | https://github.com/LuSrackhall/wang_pu_tong/actions/runs/50441769222 | 已跑通 | — | — |
| LC-030 | 成长 | 杀进程重启 | 杀进程重启后数据仍在 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现；LLM 报告里的「建议固化的路径」 | 第 10 批 |
| LC-031 | 成长 | 异常输入 | 非法输入/边界输入 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 11 批 |
| LC-032 | 成长 | 重复操作 | 重复点击/重复提交 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 11 批 |
| LC-033 | 成长 | 授权 | 管理授权：授权成功/失败 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 11 批 |
| LC-034 | 成长 | 多设备配对/同步 | 多设备同步冲突 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差；审计发现 | 第 12 批 |
| LC-035 | 成长 | 数据量增长 | 大商品档案导入导出 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 12 批 |
| LC-036 | 成长 | 断网 | 断网后恢复同步 | — | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 12 批 |
| LC-037 | 日常经营 | 多单位 / 拆箱单 | 小店日常：多单位、拆箱单的日常经营 | daily-store-life.md | Android + Windows | 缺 | — | 待排期 | 固定 E2E 覆盖差 | 第 13 批 |

口径（按 plan-review F1–F3 落定）：

- F1 排期：第 1 批按点名取 LC-005 首次开班 → first-shift.md、LC-018 备份恢复 → backup-restore.md、LC-029 断网 → offline-checkout.md；第 2 批起按剩余编号升序每 3 张一组续排，共 12 批。
- F2 与 J1–J9 基线覆盖判定的承接口径：新台账承接 `## LLM 用户视角 E2E 场景卡覆盖（J1–J9）` 的基线覆盖判定；承接行（LC-001~LC-004、LC-015、LC-017）不写 缺/—，其 覆盖状态 沿用 部分、场景卡 填对应基线场景卡（new-store-first-sale.md / returns.md / stock-shift-report.md），结论 待验证。其余行为首版未覆盖：覆盖状态=缺、场景卡=—、最近 run=—、结论=待排期。
- F3 覆盖状态与结论分开：覆盖状态只取 已覆盖 / 部分 / 缺 三态（部分 = 只覆盖该场景一部分环节）；结论只取 已跑通 / 有缺陷 / 待验证 / 待排期 四值。走查失败/有缺陷不等于「部分」覆盖。

## 模拟条码数据（摄像头真扫码的替代）

- 摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）。
- 固定条码样本与注入入口：`apps/pos_app/integration_test/helpers/barcode_samples.dart` 的 `kMockBarcodeSample` / `injectBarcodeSample(tester, barcode)`；在收银页的扫描结果入口（`checkout-barcode-field` + `checkout-barcode-add`）注入条码样本，走与真扫码相同的 `CheckoutController.addByBarcode` 业务路径。
- 固定 E2E 用例：`j09_barcode_sample_test.dart`（J9）。

## Artifact 命名与保留期

| Workflow | Artifact 名 | 路径 | 保留期 |
| --- | --- | --- | --- |
| E2E / Android | `e2e-android-${{ github.run_id }}-${{ github.run_attempt }}` | `e2e-artifacts/**` | 14 天 |
| E2E / Windows | `e2e-windows-${{ github.run_id }}-${{ github.run_attempt }}` | `e2e-artifacts/**` | 14 天 |
| E2E / Apple | `e2e-apple-${{ github.run_id }}-${{ github.run_attempt }}-${{ matrix.shard_name }}` | `e2e-artifacts/**` | 14 天 |
| E2E / LLM 用户视角 | `e2e-llm-${{ github.run_id }}-${{ github.run_attempt }}` | `e2e-artifacts/llm/**` | 14 天 |
| E2E / LLM 用户视角（Windows） | `e2e-llm-windows-${{ github.run_id }}-${{ github.run_attempt }}` | `e2e-artifacts/llm/**` | 14 天 |

- 上传步骤均为 `actions/upload-artifact@v4` 且 `if: always()`：失败 run 也保留 artifact。
- 固定 E2E artifact 内容：`e2e-artifacts/android-e2e.log`、`e2e-artifacts/windows-e2e.log`、`e2e-artifacts/apple-<shard>-e2e.log`（`macos`/`ios-1`/`ios-2`，每个分片 artifact 各一份）、`e2e-artifacts/screenshots/<journey>/<NN>.png`（`E2E_ARTIFACT_DIR: e2e-artifacts`）。
- 固定 E2E 截图：Android 的测试进程在设备内，截图写应用文件目录（`files/e2e-artifacts/screenshots/<journey>/<NN>.png`），workflow 在测试后用 `adb exec-out run-as dev.wangputong.pos_app tar` 拉回 `e2e-artifacts/screenshots/**`；macOS 的 App 有 App Sandbox，写不了 `E2E_ARTIFACT_DIR`（`Operation not permitted`），截图写应用容器 `getApplicationSupportDirectory()/e2e-artifacts/screenshots/<journey>/<NN>.png`，由 `tools/ci/e2e-apple-run.sh` 拷回；Windows 等其它桌面端没有 integration_test 的 captureScreenshot 原生实现，用 `captureImage()` 的 RepaintBoundary 渲染截图直接写 `E2E_ARTIFACT_DIR/screenshots/<journey>/<NN>.png`。`JourneyDriver.screenshot()` 对单次截图设 30s 超时：Android 的 `takeScreenshot` 偶发不返回（不抛错，整条用例静默到 watchdog 300s 静默阈值被杀），超时按截图失败告警、不影响用例结果。
- LLM artifact 内容：`e2e-artifacts/llm/<run_id>/trajectory.jsonl`、`screenshots/step-*.png`、`observations/step-*.{json,txt}`、`report.md`、`report.json`、`report.agent.json`、`logs/`、`run-meta.json`。

## Fail-fast 与 CI 等待纪律

- 固定 E2E 三个 workflow 的 `flutter test` 步骤都包 `tools/ci/e2e-watchdog.sh`：Android step 自身 `timeout-minutes: 60`、watchdog 总时 3000 秒（第二批新增 J13/J14 后原 15 分钟不够，2026-12-19 上调；补 J24/J25/J26 后 1500s 不够，2026-12-23 上调；补 J27 后 2026-12-25 上调；补 J28 后 2027-01-01 +300s）；Windows step 自身 `timeout-minutes: 43`、watchdog 总时 2100 秒（新增 J19 后原 15 分钟不够，2026-12-20 上调；补 J27 后 2026-12-25 上调；补 J28 后 2027-01-01 +300s）；Apple step `timeout-minutes: 93`、watchdog 总时 5100 秒（逐文件重跑 9 个文件超原 15 分钟，iOS 30 分钟只到 j09，2026-12-17 上调；补 J22–J26 后 iOS 26 个文件累计超 45 分钟，2026-12-23 上调预算并拆 2 个 iOS 分片；补 J27 后 2026-12-25 上调；补 J28 后 2027-01-01 +300s，按命中 J28 的分片口径）；watchdog 在日志静默 300 秒或日志出现失败标记（`[E]`、`Some tests failed`、`Flutter 框架错误`、`未捕获错误`）时立即 kill 测试进程并退出 124（非零），不再用 job timeout 兜底。
- CI 等待纪律：等待 E2E 结果必须主动轮询（`gh run view <run-id> --json status,conclusion` / `gh run view <run-id> --log`）；一看到失败或 watchdog 终止，立即读取日志（或下载 artifact）并派人处理，不能等 job timeout 自动取消才知道。

## 失败复现步骤

1. 打开失败的 run：PR 的 `E2E / Android` 或 `E2E / Windows` 检查 → Details，或 `gh run list --workflow e2e-android.yml`。
2. 在该 run 页面下载 artifact `e2e-android-<run_id>-<run_attempt>`（Windows 为 `e2e-windows-<run_id>-<run_attempt>`，Apple 为 `e2e-apple-<run_id>-<run_attempt>-<shard>`（`macos`/`ios-1`/`ios-2`），LLM run 为 `e2e-llm-<run_id>-<run_attempt>`），解压 `e2e-artifacts/`。
3. 固定 E2E：看 `e2e-artifacts/android-e2e.log` / `e2e-artifacts/windows-e2e.log` / `e2e-artifacts/apple-<shard>-e2e.log` 的失败用例与堆栈（`--reporter expanded`），对照 `e2e-artifacts/screenshots/<journey>/<NN>.png` 的失败现场。
4. LLM 用户视角：看 `e2e-artifacts/llm/<run_id>/trajectory.jsonl` 的最后一步、`screenshots/step-NNN.png`、`observations/step-NNN.txt`、`report.md` / `report.json` / `report.agent.json`；`run-meta.json` 记录 run_id、sha、model、agent_cli、goal、start/end、steps_used；`logs/run.log` 是 CLI 的流式输出（已脱敏）。
5. 复现：同一 run 用 GitHub 的 **Re-run all jobs**（或 `gh run rerun <run-id> --failed`）重跑；需要新 run 时对 PR 分支触发 `e2e-android.yml`（推同一 commit），或 `gh workflow run e2e-llm.yml -f goal='...' -f max_steps=30 -f max_minutes=20`。复现均在 GitHub hosted runner 上进行，不要在本机搭环境。
6. 记录：run URL、失败用例/阶段名、日志行与截图文件名。

## 新增固定用例步骤

1. 在 `apps/pos_app/integration_test/` 新增 `jNN_<journey>_test.dart`（按 J1~J28 之后顺延编号）。
2. 用 `helpers/e2e_harness.dart` 的 `initE2EBinding()`、`resetLedger()`、`launchApp(tester)`、`pumpUntilVisible(finder, timeout: 30s)`、`tapByText`、`enterText`；跨旅程步骤用 `helpers/journey_driver.dart`。不 override 任何 provider，走真实 App 依赖图、真实 SQLite 账本。
3. `setUp` 调 `resetLedger()`：每例独立、可单独跑；无网络、无真实时钟依赖、无随机；固定测试数据。
4. 每步用 `JourneyDriver.step` 的内置截图（或 `JourneyDriver.screenshot()`）：Android 走 `IntegrationTestWidgetsFlutterBinding.instance.takeScreenshot('<journey>-<NN>')`（先 `convertFlutterSurfaceToImage()`）；Windows 等桌面端走 `captureImage()`（RepaintBoundary）。截图存 `E2E_ARTIFACT_DIR/screenshots/<journey>/<NN>.png`（失败也留）。
5. 需要扫码的用例用模拟条码样本：`helpers/barcode_samples.dart` 的 `injectBarcodeSample(tester, barcode)` 在扫描结果入口注入条码样本，不依赖摄像头。
6. 更新 `apps/pos_app/integration_test/README.md` 与上表旅程清单；本地单跑命令 `cd apps/pos_app && flutter test integration_test -d emulator-5554`，正式运行走 CI 的 `E2E / Android`。
7. 开 PR 跑 `E2E / Android` required check；故意改坏核心流程的 mutant PR 必须失败并被 required check 阻止（证明是真门禁）。

## LLM 用户视角 E2E 报告 → 城市 triage

LLM 用户视角 E2E 只负责「把问题说清楚」：report.md / report.json 记录现象、步骤、证据、复现，报告交回城市（Gas City）。LLM 不直接改固定 E2E 用例，也不直接开 PR。

1. 下载 LLM run 的 artifact `e2e-llm-<run_id>-<run_attempt>`，取出 `report.md` 与 `report.json`（四节固定标题：`## 建议固化的路径` / `## 过期应删的用例` / `## 应修的缺口` / `## 设计/体验质疑`）。
2. GitHub Issue 入口：报告交回后逐条建 GitHub Issue——用 `dart run tools/e2e_llm/file_issue.dart <report.json> --run-url https://github.com/<owner>/<repo>/actions/runs/<run_id>`（或 `.github/ISSUE_TEMPLATE/llm_user_perspective.yml` 模板）；标题 `[LLM 用户视角] ...`，正文六要素（run 链接、场景卡/平台、现象、步骤、复现、证据），两个标签（`source:llm-user-perspective｜LLM 用户视角来源` + `needs-triage｜待分诊`）。
3. 用 `github-issue-triage` + `docs/e2e/llm-issue-triage-rubric.md` 分诊：先按 report 的 steps 在 main 上独立复现（issue-triager），再按固定 verdict / priority / recommended_next_action 词表判定。发现类型为「设计/体验质疑」的 Issue 属第四种发现类型：不套 defect 六值 verdict、不做「按 steps 在 main 独立复现」，按 `enhancement｜功能增强` 产品评估。
4. 按固定词表映射处理：reproduced → fix；not_reproduced → test_hardening；needs_info → ask_reporter；not_a_bug → 解释清楚后 close；duplicate → 关联原 issue 关闭；security_sensitive → 安全流程；建议类 → enhancement 产品评估；设计/体验质疑 → enhancement｜功能增强 产品评估。
5. 关闭前必须评论解释（即使 not_a_bug）。
6. 判定与后续记入 [loop-records.md](./e2e/loop-records.md) 的固定表（`日期 | LLM run | triage bead | 判定 | 后续 bead | 结论`）。

权限只读：LLM 结论不能直接改主分支（`permissions: contents: read`）。

一条完整记录要同时具备：LLM run 链接、GitHub Issue 编号、判定、后续 bead。缺任一项时结论记「待办」，补齐后再改成「已判定」。

## 未验证清单

- 摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）。
- HarmonyOS 的 UI 验收：无 GitHub-hosted 设备/模拟器，按 ADR-0004 走真机验收（真机运行、扫码、外设）。
- 其它依赖实体硬件的能力（如蓝牙、打印机）：未验证（模拟器无对应硬件）

模拟器测不了的硬件能力如实标「未验证」，不得假装覆盖；本清单是覆盖范围的边界。
