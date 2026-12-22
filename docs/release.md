# 发布与版本管理

本文档描述旺铺通的 edge / beta / stable 渠道发布、版本管理、签名 Secrets、分阶段放量与回滚流程，对应 [ADR-0002](./decisions/ADR-0002-release-strategy.md) 与 [ADR-0005](./decisions/ADR-0005-platform-build-tiers.md)。CI 与分支保护见 [ci.md](./ci.md)。

## 渠道模型

| 渠道 | 来源 | 触发方式 | 受众 | 审批 |
| --- | --- | --- | --- | --- |
| edge | `main` 上 CI、E2E / Android、E2E / Windows 同 head_sha 全绿后的自动构建 | `edge.yml`（`workflow_run`）或手动 | 内部、种子门店 | 无 |
| beta | `v*-rc.*` / `v*-beta.*` 预发布标签 | `release.yml` 手动触发 | 种子门店、内部员工 | `beta` Environment（可选审批） |
| stable | `v*` 正式标签 | `release.yml`（tag push） | 全量门店 | `stable` Environment（至少 1 名 Required reviewer） |

渠道演进：`edge` → `beta` → `stable`。edge 每次构建自动发布 GitHub Pre-release `edge-<YYYYMMDD-HHMM>-<short sha>`；beta 使用预发布标签验证候选版本；stable 从 edge 已测试产物提升，不重新编译。

## 工作流一览

| 工作流 | 文件 | 触发条件 | 作用 |
| --- | --- | --- | --- |
| Release Please | `.github/workflows/release-please.yml` | `push`（main）、手动 | 维护版本 PR：更新 `apps/pos_app/pubspec.yaml` 版本与 `CHANGELOG.md`，合并后创建 `v*` 标签与 changelog Release |
| Edge | `.github/workflows/edge.yml` | `CI`、`E2E / Android`、`E2E / Windows` 在 main 完成后（`workflow_run`，gate 按同 head_sha 校验三条全绿）、手动 | 构建 Android APK/AAB 与 Windows 安装包，发布 edge Pre-release 与 `SHA256SUMS` |
| Release | `.github/workflows/release.yml` | `push` tag `v*`、手动指定标签 | 将同一 commit 的 edge 产物提升为 beta/stable Release（不重编，校验 SHA256） |

Edge 的 `workflow_run` 同时监听 `CI`、`E2E / Android`、`E2E / Windows`（branches: main）的完成事件；`gate` job 用 GitHub API 按 `github.event.workflow_run.head_sha` 查询同一 `head_sha` 三条 workflow 的最新结论，全部 `success` 才构建发布，避免任一门禁失败仍产出 edge 包；`workflow_dispatch` 手动直发。

## 版本管理（release-please + Conventional Commits）

- 版本号唯一来源：`apps/pos_app/pubspec.yaml` 的 `version: X.Y.Z+N`（对外版本 `X.Y.Z`，构建号 `+N`）。
- 配置文件：
  - `release-please-config.json`：release 类型 `dart`，包路径 `apps/pos_app`，标签格式 `vX.Y.Z`（`include-component-in-tag: false`）。
  - `.release-please-manifest.json`：记录当前已发布版本基线。
- 每次 push 到 `main`，Release Please 会根据 Conventional Commits 计算下一个版本并创建/更新版本 PR（包含 `CHANGELOG.md` 与 `pubspec.yaml` 版本变更）。合并版本 PR 后自动创建 `vX.Y.Z` 标签与 GitHub Release。
- Commit 类型与版本规则：

| Commit 前缀 | 版本影响 |
| --- | --- |
| `feat:` | minor（0.x 阶段 0.1.0 → 0.2.0） |
| `fix:` | patch（0.2.0 → 0.2.1） |
| `feat!:` / `BREAKING CHANGE:` | 1.0.0 前按 `bump-minor-pre-major` 升 minor |
| `chore:` / `docs:` / `ci:` / `test:` / `refactor:` | 不单独产生版本 |

- 版本 PR 的 CI：默认 `GITHUB_TOKEN` 创建的 PR 不会触发新的 workflow，因此必须配置仓库 Secret `RELEASE_PLEASE_TOKEN`（细粒度 PAT，具备 `contents: write` 与 `pull-requests: write`）。该 PAT 是自动发布链路的硬性前提，同时解决两个问题：版本 PR 的 CI 触发，以及 release-please 创建的 `v*` tag 触发 `release.yml`（`GITHUB_TOKEN` 创建的 tag 不会触发新 workflow）。`release-please.yml` 在缺少该 Secret 时会直接报错退出。
- 仓库设置：**Settings → Actions → General → Workflow permissions** 勾选 *Allow GitHub Actions to create and approve pull requests*。

### 无 PAT 的手动发布

若暂未配置 `RELEASE_PLEASE_TOKEN`，可手动合并版本 PR（CI 需手动触发），然后执行：

```bash
gh workflow run release.yml --repo <owner>/<repo> -f tag=vX.Y.Z
```

`workflow_dispatch` 路径与 tag 触发复用同一套提升与校验逻辑（等待同 commit 的 edge 产物、严格校验 SHA256、stable Environment 审批）。

## 签名 Secrets

### Android（已接入 edge.yml）

在 **Settings → Secrets and variables → Actions** 配置：

| Secret | 用途 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 上传密钥库（`.jks`）的 base64 内容 |
| `ANDROID_KEYSTORE_PASSWORD` | 密钥库密码 |
| `ANDROID_KEY_ALIAS` | 签名密钥别名 |
| `ANDROID_KEY_PASSWORD` | 签名密钥密码 |

`edge.yml` 的 Android job 在构建前解码密钥库到 `$RUNNER_TEMP`，生成 `apps/pos_app/android/key.properties`；`apps/pos_app/android/app/build.gradle.kts` 检测到该文件时使用 release 签名配置，否则回退 debug 签名并在构建日志与 `BUILD-INFO.txt` 中标注。stable 提升的是 edge 同一批签名产物，不会重新签名。

Android edge 产物另在 `edge.yml` 的 `android-smoke` job 做安装启动冒烟（`tools/ci/android-edge-smoke.sh`）：Android 模拟器上全新安装 APK 启动并断言首屏「扫码或输入条码」出现；随后把 v4 时代旧库放进应用数据目录覆盖安装启动，确认旧库在 v5 迁移中自动重置后仍能到首屏。冒烟失败时 `publish` 不出包。

### Windows（已接入 edge.yml）

Windows 客户端仅支持 Windows 10/11 x64。安装包与便携包都随包内置 Microsoft 官方签发的
VC++ 2015-2022 x64 Redistributable（`vc_redist.x64.exe`，从 `https://aka.ms/vc14/vc_redist.x64.exe`
下载）及其提取出的 `MSVCP140.dll` / `VCRUNTIME140.dll` / `VCRUNTIME140_1.dll`，可合法再分发：

- **安装包**：按用户安装，无需管理员权限；安装结束时先静默执行
  `vc_redist.x64.exe /install /quiet /norestart`，再启动应用。若系统已安装新版运行库，
  redistributable 会直接返回成功。
- **便携包**：解压后在 `runtime/vc_redist.x64.exe` 找到同一官方 redistributable；若目标机器
  缺少运行库，先以当前用户身份执行该文件，再运行 `pos_app.exe`。
- CI 在打包前校验 `pos_app.exe`、插件 DLL 与随包 DLL 的 PE 静态导入闭包，缺
  `MSVCP140.dll` / `VCRUNTIME140.dll` / `VCRUNTIME140_1.dll` 或出现未随包的系统外依赖时失败；
  同时用带启动探针的发布包可执行文件做启动冒烟，缺 DLL 导致加载失败时失败。
- 源码级 `flutter test integration_test` 不能替代发布包冒烟；发布包检查在 `CI / Windows`
  与 Windows 发布构建中执行。

Windows 签名仍为后续任务，预留 Secrets 名称：`WINDOWS_CERTIFICATE_BASE64`、
`WINDOWS_CERTIFICATE_PASSWORD`；当前 Windows 产物为 unsigned，仅用于内部/种子店测试。

### 安全要求

- Secrets 只通过环境变量注入，禁止在日志、脚本回显或构建产物中打印密钥内容。
- 密钥库与证书文件只写入 `$RUNNER_TEMP`，不进入仓库（`apps/pos_app/android/.gitignore` 已忽略 `key.properties`）。
- 轮换密钥后需重新配置全部四个 Secret，并至少完成一次 edge 构建验证签名状态。

## 稳定版发布流程

1. **准入条件**：edge 至少稳定运行 3 天、无 P0/P1 缺陷；每次 edge 发布可安装、可启动并完成一单收银（ADR-0002 验证方式）。
2. **生成版本 PR**：确认 `main` 上的 Conventional Commits 完整；等待 Release Please 创建/更新版本 PR，CI 全绿后合并。
3. **打标签**：Release Please 在版本 PR 合并后自动创建 `vX.Y.Z` 标签（也可由维护者按同一版本手工创建）。
4. **stable 审批**：`release.yml` 的 release job 位于 `stable` Environment，等待 Required reviewer 审批。
5. **提升产物**：按标签指向的 commit 找到 `edge-<YYYYMMDD-HHMM>-<short sha>`，下载全部资产；提升前断言 `wangputong-setup-*-x64.exe`、`wangputong-windows-x64-portable-*.zip`、`BUILD-INFO.txt`、`BUILD-INFO-windows.txt`、`SHA256SUMS` 全部存在，并严格校验全部哈希（任一缺失或校验失败即失败）；缺失 edge 产物时 workflow 直接失败，不会重新编译或使用占位产物。命名说明：`BUILD-INFO.txt` 来自 Android 任务，`BUILD-INFO-windows.txt` 来自 Windows 任务，二者都必须存在。
6. **版本一致性**：`release.yml` 校验标签 `vX.Y.Z` 与 `apps/pos_app/pubspec.yaml` 的 `version` 完全一致，防止漏合版本 PR。
7. **发布**：校验后的同名产物上传到 `vX.Y.Z` GitHub Release；stable Release 默认由 `gh release create --generate-notes` 按提交生成变更说明，release-please 的 `CHANGELOG.md` 仅用于版本 PR/人工参考。同 tag 的已有 Release 会以 `--clobber` 更新资产。
8. **分发**：Android/鸿蒙 AAB/HAP 上传对应商店按比例放量；Windows zip 推送到自动更新通道。

## 分阶段放量

### Android / 鸿蒙（应用商店）

| 阶段 | 比例 | 最短观察时间 | 继续条件 |
| --- | --- | --- | --- |
| 1 | 10% | 24 小时 | 无 P0/P1，崩溃率/ANR 不高于上一版 |
| 2 | 50% | 24–48 小时 | 无 P0/P1，核心账目功能无异常反馈 |
| 3 | 100% | — | 完成门店抽检（开单、退货、日结、同步） |

- 任一阶段出现 P0/P1（无法启动、账目错误、数据损坏、收银阻塞）立即暂停放量并进入回滚流程。
- beta 渠道（`v*-rc.*`）先于 stable 在种子门店验证不少于 3 天。

### Windows 自动更新

- 分波推送：内部/种子门店 10% → 50% → 100%，每波至少观察 24 小时。
- 每波前检查更新成功率与启动成功率；异常时把更新清单切回上一版。

## 回滚流程

### 触发条件

- stable 版本出现 P0/P1 缺陷，且 24 小时内无法用热修复解决。
- 放量指标明显劣于上一版（崩溃率、启动失败率、账目相关投诉）。

### 操作步骤

1. **冻结放量**：商店后台暂停（Halt rollout）当前版本；Windows 自动更新通道切换到上一稳定版本；通知值班与门店支持。
2. **定位上一版**：`gh release list --exclude-drafts --json tagName,publishedAt --jq 'sort_by(.publishedAt) | reverse | .[0:5]'`，确认上一版 stable 标签与对应 `SHA256SUMS`。
3. **校验上一版资产**：
   ```bash
   gh release download v0.1.0 --dir rollback-assets
   (cd rollback-assets && sha256sum -c SHA256SUMS)
   ```
4. **回填 GitHub Release**：删除故障版本资产并上传上一版（资产名以发布记录为准）：
   ```bash
   gh release delete-asset v0.2.0 <broken-asset> --yes
   gh release upload v0.2.0 rollback-assets/* --clobber
   gh release edit v0.2.0 --notes "已回滚至 v0.1.0 产物，原因：<issue>"
   ```
5. **发布补丁版本（推荐）**：按版本递增新建补丁 tag（如 `v0.2.1`）并重新执行 `release.yml`，让自动更新与商店使用正常版本号；禁止直接修改已发布版本号。
6. **商店回滚**：Android/鸿蒙商店不支持降级安装时，上传上一版 AAB/HAP 作为新版本发布，或使用商店自带回滚能力；通知门店重新安装上一版。
7. **验证与复盘**：抽检门店完成开单、退货、日结、同步；记录事故原因、影响范围与改进项。

### 回滚演练

- **本地脚本演练**（每次修改发布流程后执行）：
  ```bash
  tools/release/rollback-drill.sh
  ```
  脚本在临时目录模拟“上一版 stable / 故障版”两套发布资产，验证：上一版 SHA256 校验、故障资产删除与回填、回填后与上一版逐文件哈希一致、篡改资产被校验拒绝。
- **真实演练**：每次 stable 发布后 24 小时内，按上文步骤 2–4 对上一版执行一次下载、校验与回填到演练标签，并记录演练结果。

### 回滚检查清单

- [ ] 已暂停全部渠道放量
- [ ] 上一版 stable 资产已下载并通过 `sha256sum -c SHA256SUMS`
- [ ] 故障版本资产已删除，上一版资产已回填并复核校验和
- [ ] 补丁版本 tag 已创建并完成 stable 审批
- [ ] 门店抽检完成（开单/退货/日结/同步）
- [ ] 事故记录与复盘已归档

## GitHub Environment 设置

| Environment | 配置 |
| --- | --- |
| `stable` | Required reviewers 至少 1 人；Deployment branches and tags 仅允许 `v*` 标签 |
| `beta` | 可选 Required reviewers（种子发布可不设审批）；仅允许 `v*-rc.*` / `v*-beta.*` 标签 |

`release.yml` 依据标签是否含 `-` 自动选择 `beta` 或 `stable` Environment：`v0.2.0-rc.1` 走 beta 且发布为 Pre-release，`v0.2.0` 走 stable 正式发布。

## 验证

- 修改 workflow 后执行 `go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/*.yml`。
- Release Please 配置使用 `python3 -m json.tool release-please-config.json` 与 `.release-please-manifest.json` 做语法检查。
- 回滚演练执行 `tools/release/rollback-drill.sh`，输出 `rollback drill: PASS`。
- 发布演练：合并一次版本 PR，确认 tag `vX.Y.Z` 自动创建、`release.yml` 找到对应 edge 产物并通过 stable 审批后完成发布。
