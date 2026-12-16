# 交付说明：版本管理链路（WP-5）

> 依据 `context.md` 的「15:56 用户澄清（最高优先级，覆盖上面第 1 条）」：原「把 GC_APP_VERSION 补全为 0.1.0+1」的方案作废，改为让 App 显示与当前 Release 一致的 edge 构建号。

- **软件显示的版本号 = 对应 Release 的版本号。** edge 阶段显示 Release 页的 edge 号：GitHub Pre-release tag `edge-<YYYYMMDD-HHMM>-<short sha>`，标题 `Edge <short sha>`（如 `edge-20261215-0659-f7f005c` / 标题 `Edge f7f005c`）；0.1.0 正式版发布后显示 `0.1.0`。edge 现有命名模式不改。
- **不要在界面显示 0.1.0 / 0.1.0+1**（0.1.0 尚未发布，是错误口径）。`apps/pos_app/pubspec.yaml:4` 的 `version: 0.1.0+1` 只留作内部版本源，等以后有正式版本再用；其 build 号来自 `+N` 后缀（BR-011、AC-007）。
- **软件版本 + Release 版本号 + tag 号 + commit 哈希** 链条要打通（含反馈功能信息）：软件版本取对应 Release 的版本号，Release 版本号取 GitHub Release，tag 号即 `edge-<YYYYMMDD-HHMM>-<short sha>`，commit 哈希为 tag 指向的 commit（短 7 位即 edge 号后缀）。反馈诊断已有应用版本/构建提交/构建时间字段，版本修好后 appVersion 即 edge 号。
- **Release Please 阻塞**：`.github/workflows/release-please.yml:22-30` 的 Require RELEASE_PLEASE_TOKEN 步骤因缺 `RELEASE_PLEASE_TOKEN` 每次 push 直接 `exit 1`，从未生成版本 PR / `v*` 标签、从未发生版本 bump。处理路径：在仓库 Settings → Secrets 配置细粒度 PAT（contents: write + pull-requests: write），或按 `docs/release.md` 手动 `gh workflow run release.yml -f tag=vX.Y.Z`（BR-010）。
- **文档一致性**：`docs/ci.md:91` 的「构建号使用 GitHub run number」是过时表述，与 `apps/pos_app/pubspec.yaml` 的 `version` 唯一来源冲突，应按 `+N` 口径更正理解（TS-010）；`docs/release.md:27` 的「版本号唯一来源」表述原本一致。
- **显示链路确认**：`apps/pos_app/lib/app/app_info.dart:5-8` 的 `GC_APP_VERSION` 默认值、`apps/pos_app/lib/app/device/device_info.dart:83`、`apps/pos_app/lib/features/settings/settings_page.dart:37`、`apps/pos_app/lib/features/settings/device_info_page.dart:36-37` 只读 `AppInfo.version`，无 Dart 改动（TS-008、BR-007、AC-003）。
