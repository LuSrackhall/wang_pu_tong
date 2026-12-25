# CI 与发布

本文档描述旺铺通的 GitHub Actions CI 基线、发布骨架、分支保护与 GitHub Environment 设置，对应 [ADR-0002](./decisions/ADR-0002-release-strategy.md) 与 [ADR-0003](./decisions/ADR-0003-ci-first-testing.md)。发布渠道、版本管理、签名 Secrets、分阶段放量与回滚细节见 [release.md](./release.md)。

## 工作流一览

| 工作流 | 文件 | 触发条件 | 作用 | 是否必需检查 |
| --- | --- | --- | --- | --- |
| CI | `.github/workflows/ci.yml` | `pull_request`（main）、`push`（main）、手动 | Ubuntu + Windows 主门禁：格式、分析、测试、构建与 Windows 安装包检查 | 是 |
| Release Please | `.github/workflows/release-please.yml` | `push`（main）、手动 | 维护版本 PR（`pubspec.yaml` 版本 + `CHANGELOG.md`），合并后创建 `v*` 标签 | 否 |
| Edge | `.github/workflows/edge.yml` | `workflow_run`（CI、E2E / Android、E2E / Windows 在 main 完成后，gate 按同 head_sha 校验三条全绿）、手动 | 构建并发布 `edge-<YYYYMMDD-HHMM>-<sha>` Pre-release | 否 |
| Release | `.github/workflows/release.yml` | `push` tag `v*`、手动 | 将 edge 已验证产物提升为 beta/stable Release（不重编，校验 SHA256） | 否（stable 需 Environment 审批） |
| Build Apple | `.github/workflows/build-apple.yml` | `workflow_run`（CI 完成后）、手动 | macOS 异步构建 iOS/macOS，非阻塞 | 否 |
| Build HarmonyOS | `.github/workflows/build-harmony.yml` | `workflow_run`（CI 完成后）、手动 | Ubuntu 异步构建 HarmonyOS NEXT HAP，非阻塞 | 否 |
| Attach Platform Artifacts | `.github/workflows/attach-platform-artifacts.yml` | `workflow_run`（Build Apple / Build HarmonyOS 完成后） | 将未签名 Apple/鸿蒙产物附加到对应 `edge-<YYYYMMDD-HHMM>-<sha>` Release | 否 |
| Sim Nightly | `.github/workflows/sim-nightly.yml` | 每日 02:00（CST）定时、手动 | 长时间随机模拟并保留失败种子 | 否 |
| E2E / Android | `.github/workflows/e2e-android.yml` | `pull_request`（main）、`push`（main）、手动 | Ubuntu + KVM + Android 模拟器（x86_64）跑固定 E2E 套件 `flutter test integration_test`，核心用户旅程主门禁 | 是 |
| E2E / Windows | `.github/workflows/e2e-windows.yml` | `pull_request`（main）、`push`（main）、手动 | windows-latest 的 Flutter 桌面 integration_test，核心用户旅程主门禁 | 是 |
| E2E / Apple | `.github/workflows/e2e-apple.yml` | `workflow_run`（E2E / Android 完成后）、手动 | Apple（macOS/iOS）异步 E2E（workflow_run、按 commit SHA 追踪、macOS + iOS 2 分片、非 required、不阻塞） | 否 |
| E2E / LLM 用户视角 | `.github/workflows/e2e-llm.yml` | 每日 02:17（CST）定时、手动 | Android 模拟器 + Windows 桌面 + Claude Code / Codex CLI 用户视角探索 E2E，上传轨迹/截图/报告 artifact，报告交回城市 triage（GitHub Issue 入口：逐条建 GitHub Issue，github-issue-triage 分诊） | 否 |

E2E 各工作流为独立 workflow，不改 `.github/workflows/ci.yml`，不改变既有 CI 的触发与节奏，不降低现有 CI 门禁；平台分层沿用 ADR-0005：Android/Windows 主门禁（同步、阻塞合并），Apple 异步（workflow_run、按 commit SHA 追踪、非 required、不阻塞）；HarmonyOS 无 GitHub-hosted 设备/模拟器，不做 GitHub-hosted E2E，平台功能验收按 ADR-0004 走真机验收。详见 [e2e.md](./e2e.md)。

## 覆盖率门槛

`CI / Ubuntu` 的 `Test ledger_core` 步骤用 `--coverage-path=coverage/ledger_core.lcov --branch-coverage` 生成 LCOV 报告；`tools/ci/check-coverage.sh` 校验 `packages/ledger_core` 行覆盖率 ≥85%、核心同步/投影模块（`lib/src/sync`、`lib/src/projections`）分支覆盖率 ≥75%，不达标即失败。报告以 `ledger-core-coverage` artifact 上传。

## 平台构建分层

- **主门禁（同步、阻塞合并）**：Android 与 Windows。`CI / Ubuntu`、`CI / Windows` 是 required checks，任何 PR 必须通过。
- **异步平台（非阻塞）**：macOS/iOS 与 HarmonyOS NEXT 由独立 workflow 在 `ci.yml` 成功后异步启动；失败不阻塞主分支合并，但必须记录并排期修复（异步不等于不管）。
- **按 commit SHA 追踪**：`build-apple.yml` 与 `build-harmony.yml` 的 concurrency 组按 `head_sha` 隔离且不取消旧运行，每次构建天然对应一个版本，多版本并行时可按顺序处理问题。
- **产物归档**：异步构建成功后，`attach-platform-artifacts.yml` 会把 `apple-builds-unsigned-<sha>.zip`、`harmonyos-hap-unsigned-<sha>.zip` 附加到同一 `edge-<YYYYMMDD-HHMM>-<sha>` Release；这些是未签名的开发/QA 产物，不能直接安装。

详见 [ADR-0005](./decisions/ADR-0005-platform-build-tiers.md)。

## 触发与并发

- `ci.yml` 在 PR 与 main push 时运行；同一 PR/分支的旧运行会被 `concurrency` 自动取消，避免重复占用 runner。
- `edge.yml` 的 `workflow_run.workflows` 同时监听 `CI`、`E2E / Android`、`E2E / Windows` 三条工作流（branches: main，completed），也可手动触发；`gate` job 用 GitHub API 按 `github.event.workflow_run.head_sha` 查询同一 `head_sha` 三条 workflow 的最新结论，全部 success 才放行 `android`/`windows`/`publish` 构建与发布，否则跳过；`workflow_dispatch` 保留手动直发。同一分支的新构建会取消旧构建。
- `release.yml` 仅由 `v*` 标签（或手动指定标签）触发，发布过程不取消（`cancel-in-progress: false`），避免中断正在进行的 stable 发布。
- `build-apple.yml` 通过 `workflow_run` 监听 `CI` 工作流完成事件，只在其成功后、且分支为 main 时启动；它是独立的异步 workflow，不会出现在 PR 的必需检查中，也不会阻塞 ci。其 concurrency 按 commit SHA 隔离，不取消历史版本的构建。
- `build-apple.yml` 的 `macos-latest` GitHub-hosted macOS arm64 runner 容量紧张时，`Build Apple / macOS` job 会 15 分钟未被 runner 获取即被 cancelled（`runner_id=0`、无任何 step 运行，check-run 注释 `The job was not acquired by Runner of type hosted even after multiple attempts`）：是容量队列问题、非代码回归。操作约定：对同一 run 反复 `gh run rerun <run-id> --failed`（同 sha 重跑，concurrency 按 head_sha 隔离不取消历史版本）直到获得 runner 并成功（先例：b78f83e 的 run 51038307276 attempt 4 成功；6fe0f85 的 run 51058078921 在 attempts 1–6 被取消后 attempt 7 成功）；成功后 `attach-platform-artifacts.yml` 自动附加 `apple-builds-unsigned-<sha>.zip` 到同 commit 的 edge Release。无可用备用 runner 标签，且 job 未获 runner 时 workflow 不执行任何 step、无法在 workflow 内重试：不修改 `build-apple.yml`。
- `build-harmony.yml` 同样通过 `workflow_run` 在 `CI` 成功后启动，使用 Ubuntu runner 安装华为命令行工具与 CPF-Flutter 构建 `ohos-arm64` HAP；非必需检查、不阻塞主流程，产物以 `harmonyos-hap` artifact 保存。
- `attach-platform-artifacts.yml` 监听 `Build Apple` 与 `Build HarmonyOS` 的完成事件，成功后把对应的未签名产物打包并附加到同一 commit 的 `edge-<YYYYMMDD-HHMM>-<sha>` Release。等待窗口 40 次 × 30 秒 = 20 分钟（job `timeout-minutes: 30` 内）。Attach 与 Edge 存在时序竞态：`Build HarmonyOS` 可能在 `E2E / Android` 等主门禁结束前就完成，而 Edge 要等 `CI`、`E2E / Android`、`E2E / Windows` 三条全部 success 后才构建发布，Attach 会被提前唤醒而等不到 edge release（先例：0e12cf7 的 Build HarmonyOS 16:02:01Z success、E2E / Android 16:07:41Z success、Edge 16:15:13Z success，原 20 次 × 30 秒的 10 分钟窗口在 16:12:38Z 超时失败）。若仍超时：先确认对应 Edge run 已 success 且该 commit 的 edge release 已存在，再对失败的 Attach run 执行 `gh run rerun <run-id> --failed` 重跑补附。
- `sim-nightly.yml` 使用 GitHub Actions 定时调度（UTC 18:00，即次日 02:00 CST），也可手动触发。
- `e2e-android.yml` 在 PR 与 main push 时全量触发（不设 path filter，保证 required check 每次上报），也可手动触发；同一 PR/分支的旧运行由 `concurrency` 自动取消。
- `e2e-windows.yml` 与 `e2e-android.yml` 同为主门禁：PR 与 main push 全量触发（不设 path filter）、required check、失败阻止合并；`windows-latest` 上跑 Flutter 桌面 integration_test，不得 `continue-on-error`。
- `e2e-apple.yml` 通过 `workflow_run` 监听 `E2E / Android` 完成事件，只在成功后、且分支为 main 时启动；按 `head_sha` 追踪（concurrency 含 head_sha，不取消历史版本），非 required、不阻塞（异步不等于不管）。iOS 逐文件 Xcode build 累计耗时长，matrix 把 iOS 按文件轮转拆 2 个分片 job 并行（`ios-1`/`ios-2`，`tools/ci/e2e-apple-run.sh` 按 `E2E_SHARD_INDEX`/`E2E_SHARD_COUNT` 选片），macOS 保持 1 个 job；预算 job 105 分钟 / step 88 分钟 / watchdog 4800s。`macos-latest` runner 容量紧张时 `E2E / Apple (macos)` 同样会 15 分钟未获取 runner 被 cancelled（与 `Build Apple` 容量取消同因、非代码回归）：按既有约定对同一 run 反复 `gh run rerun <run-id> --failed` 直到获得 runner 并成功，不修改 workflow。
- HarmonyOS 不做 GitHub-hosted E2E：GitHub-hosted ubuntu runner 无 HarmonyOS 设备/模拟器（`flutter test integration_test -d ohos` 必报 `No supported devices found`），原 `e2e-harmonyos.yml` 已删除；HarmonyOS 平台功能验收按 ADR-0004 走真机验收，可自动化的只有 `build-harmony.yml` 的构建级验证。
- `e2e-llm.yml` 由 `workflow_dispatch`（可填 goal、max_steps、max_minutes、agent_cli）与每日 UTC 18:17（次日 02:17 CST）的 `schedule` 触发；runner 安装固定版本的 Claude Code / Codex CLI 作为 agent。workflow 在起模拟器前显式预检 `LLM_E2E_API_KEY` / `LLM_E2E_BASE_URL` / `LLM_E2E_MODEL`，缺配置时 fail-fast 并指明缺项。LLM 用户视角 E2E 平台范围：只覆盖移动端 Android（移动端主平台）+ 桌面端 Windows（桌面端主平台），每个形态只保留一个主平台代表；Apple（macOS/iOS）、HarmonyOS 不做 LLM 用户视角 E2E。同 workflow 的 `llm-e2e-windows` job 在 `windows-latest` 上跑 Windows 桌面线；固定 E2E 仍全平台覆盖（Android/Windows 主门禁 + Apple 异步 + HarmonyOS 真机，平台分层沿用 ADR-0005）。e2e-llm 两个 job 的 Flutter 显式固定 3.49.0-0.1.pre（`ext.flutter.accessibility.*` 3.49.0-0.1.pre 起才有，`.fvmrc` 的 3.41.9 没有）。LLM 用户视角 E2E 只负责把问题说清楚：report.md / report.json（现象、步骤、证据、复现）→ 交回城市（Gas City）后逐条建 GitHub Issue（`tools/e2e_llm/file_issue.dart` 或 `.github/ISSUE_TEMPLATE/llm_user_perspective.yml`；标题 `[LLM 用户视角] ...`；正文六要素；两个标签）→ 用 `github-issue-triage` + `docs/e2e/llm-issue-triage-rubric.md` 分诊 → 按固定词表映射处理 → 关闭前必须评论解释 → 判定与后续记 `docs/e2e/loop-records.md`。
- E2E 等待纪律：等待 E2E 检查结果必须主动轮询（`gh run view <run-id> --json status,conclusion` / `gh run view <run-id> --log`），一看到失败立即读取日志并派人处理，不能等 job timeout 自动取消才知道。E2E 的 `flutter test` step 有 `timeout-minutes` 与 `tools/ci/e2e-watchdog.sh` 输出 watchdog（Android 55 分钟 / 总 2700s、Windows 38 分钟 / 总 1800s、Apple 88 分钟 / 总 4800s，静默 300s → 非零退出 124）。

**Edge 发布门禁**：`edge.yml` 不只看触发本次运行的单个 `workflow_run.conclusion`。`gate` job 用 GitHub API 按 `github.event.workflow_run.head_sha` 查询同一 `head_sha` 的 `CI`、`E2E / Android`、`E2E / Windows` 三条 workflow 最新结论（每条取 `created_at` 最新的一次 run），三条全部 `success` 才输出 `should_run=true` 放行 `android`、`windows`、`publish` job；任意一条非 `success` 则 `should_run=false` 跳过构建与发布。`workflow_dispatch` 保留手动直发（不经过查询）。

## 分支保护（main）

必须在 GitHub 仓库 **Settings → Branches → Branch protection rules** 为 `main` 配置以下规则：

- 勾选 **Require a pull request before merging**（单人维护阶段 required approvals 设为 0，待有第二位维护者后再提高）。
- 勾选 **Require status checks to pass before merging**，并将以下检查设为 **required**：
  - `CI / Ubuntu`
  - `CI / Windows`
  - `E2E / Android`
  - `E2E / Windows`
- 勾选 **Require branches to be up to date before merging**。
- 勾选 **Require linear history**（配合 trunk-based 开发）。
- 勾选 **Do not allow bypassing the above settings**（管理员同样禁止直推）。
- 勾选 **Do not allow force pushes** 与 **Do not allow deletions**。

> 说明：GitHub 中显示的确切检查名称为「工作流名称 / job 名称」。本仓库的 job `name` 已写成 `CI / Ubuntu`、`CI / Windows`、`E2E / Android` 与 `E2E / Windows`，修改 job 名称时需同步更新分支保护设置与本文档。

## GitHub Environment：stable

在 **Settings → Environments** 新建 `stable` 环境，并配置：

- **Required reviewers**：至少 1 人 — stable 发布必须人工审批（对应 ADR-0002 的渠道门禁）。
- **Deployment branches and tags**：仅允许 `v*` 标签（或保护 main 分支）。
- **Prevent self-review**：单人维护阶段保持关闭（否则自己无法批准 stable 发布），有第二位维护者后开启。

`release.yml` 的发布 job 声明了 `environment: stable`，因此每次 stable 发布都会等待上述审批后才执行。

## 发布流程

1. PR 合并进 `main` 且同 `head_sha` 的 `CI`、`E2E / Android`、`E2E / Windows` 全部 success 后，`edge.yml` 自动构建 Android APK/AAB 与 Windows 安装包，发布 `edge-<YYYYMMDD-HHMM>-<short sha>` Pre-release；发布资产包含 `SHA256SUMS`。
2. edge 至少稳定运行 3 天、无 P0/P1 缺陷后，用 Conventional Commits + `release-please` 生成版本号与 changelog，并给版本提交打 `v*` 标签。
3. `release.yml` 按标签指向的 commit 找到对应 `edge-<YYYYMMDD-HHMM>-<short sha>`，下载同一批产物并校验 SHA256（不重新编译），经 `stable` Environment 审批后发布 stable GitHub Release。
4. 回滚：保留上一版 stable 安装包与 `SHA256SUMS`，需要时重新上传上一版资产。

## Windows 安装包与自动更新

- `build-windows.yml` 在 `windows-latest` 上执行 `flutter build windows --release`，用 Microsoft 官方签发的 VC++ 2015-2022 x64 redistributable 同时组装安装包与便携包，并用 Inno Setup 6 生成按用户安装的 `wangputong-setup-<version>-x64.exe`（无需管理员权限），同时产出 `wangputong-windows-x64-portable-<version>.zip` 与 `SHA256SUMS-windows.txt`。
- 打包前后执行 `tools/windows/check-pe-dependencies.ps1`：扫描 `pos_app.exe`、插件 DLL 与随包 DLL 的 PE 静态导入，随包 DLL 或系统 API-set 白名单之外的缺失依赖（特别是 `MSVCP140.dll`、`VCRUNTIME140.dll`、`VCRUNTIME140_1.dll`）会让 CI 失败；`tools/windows/smoke-release.ps1` 用发布包可执行文件执行启动探针，缺 DLL 导致加载失败时退出码非零。该探针只在 CI 设置 `WANGPUTONG_SMOKE_TEST=1` 时通过 `main.dart` 的启动钩子退出，不影响正常用户启动。
- Windows 构建通过 reusable workflow 的 `source_sha` 使用触发 workflow_run 的 head_sha，禁止使用默认分支 tip；`edge.yml` 的 Windows job 会传入 `${{ github.event.workflow_run.head_sha || github.sha }}`，静态检查见 `tools/ci/check-workflow-sha.sh`。
- 安装包与便携包作为 `windows-dist` 产物上传，由 `edge.yml` 的发布 job 一并写入 edge Pre-release；`release.yml` 继续按标签提升同一批产物到 stable Release。
- 构建时通过 `--dart-define=GC_APP_VERSION`、`--dart-define=GC_BUILD_COMMIT` 与 `--dart-define=GC_BUILD_TIMESTAMP=<utc 秒>` 固化版本、提交和构建时间，用于判断 edge 更新；应用内“设置 → 应用更新”默认使用 stable 渠道，可在 edge/stable 间切换、检查 GitHub Release、下载并校验 SHA-256 后静默启动安装包。
- Windows 桌面适配包括：窗口尺寸/位置记忆、关闭进托盘、托盘菜单显示/退出、`Ctrl+Alt+P` 全局显示/隐藏，以及 `F1`～`F5` 切换收银/商品/库存/报表/设置页。
- 安装包当前未签名；签名 Secrets 落地前仅用于内部与种子店测试。

## 运行环境

- Android 构建 job 显式安装 Temurin JDK 17（`actions/setup-java@v4`）。`ubuntu-latest` 已迁移至 Ubuntu 26.04（默认 JDK 25），AGP 8.x 在 JDK 25 下会导致 Gradle 启动失败并只输出裸版本号。

## 缓存与加速

- `subosito/flutter-action@v2` 开启 `cache: true` 与 `pub-cache: true`，缓存 Flutter SDK 与 pub 依赖（缓存 key 基于版本与 `pubspec.lock`）。
- 工作流级 `concurrency` 取消同一 PR/分支的过期运行，节省 runner 时间。
- 目标：`ci.yml` 单次时长 ≤ 15 分钟（ADR-0003）；超过则需要拆分 job 或优化缓存。

## 版本约定

- CI 优先读取仓库根 `.fvmrc`（由 env-bootstrap 任务引入）中的 Flutter 版本；`.fvmrc` 不存在时使用工作流内 `DEFAULT_FLUTTER_VERSION`（当前为 `3.35.7`，作为初始化前的兜底）。
- 构建号使用 GitHub run number；对外版本号由 release-please 更新 `pubspec.yaml` 的 `version`，构建时附加 run number。

## 占位行为（Flutter 工作区初始化前）

在 `apps/pos_app/pubspec.yaml` 出现之前，各工作流的构建步骤会生成占位产物并正常通过，用于先验证 CI 骨架本身：

- `ci.yml`：Ubuntu 与 Windows job 均正常执行并输出占位说明，确保分支保护所需的检查可用。
- `edge.yml`：发布带占位文件的 `edge-<YYYYMMDD-HHMM>-<sha>` Pre-release。
- `release.yml`：找不到对应 edge 产物时生成占位 stable 资产。

env-bootstrap 完成后无需修改工作流，真实构建会自动接管。

## Secrets 与权限

- CI 基线仅使用内置 `GITHUB_TOKEN`：默认 `contents: read`，仅在 `edge.yml` / `release.yml` 的发布 job 申请 `contents: write`。
- 后续 Android 签名需要 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD` 等 Secrets；Windows 签名同理，待签名任务落地时补充。
- 工作流中不得打印任何密钥；签名相关步骤必须使用 Secrets 注入环境变量。

## 验证

- `gh workflow list` 应列出 CI、Release Please、Edge、Release、Build Apple、Build HarmonyOS、Attach Platform Artifacts、Sim Nightly、E2E / Android、E2E / Windows、E2E / Apple、E2E / LLM 用户视角 十二个工作流且状态为 `active`。
- 新建 PR 后，`ci.yml` 的 `CI / Ubuntu` 与 `CI / Windows` 以及 `e2e-android.yml` 的 `E2E / Android`、`e2e-windows.yml` 的 `E2E / Windows` 应出现在 PR 检查列表并运行。
- 手动验证：`gh workflow run ci.yml`，再用 `gh run watch` 观察结果。
- 修改工作流后，建议在本地用 `actionlint` 做语法与表达式检查（可选，不强制）。
