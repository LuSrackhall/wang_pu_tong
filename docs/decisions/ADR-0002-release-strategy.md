# ADR-0002: 发布策略（edge 持续部署 + stable 持续交付）

- **状态**: Accepted
- **日期**: 2026-12-12
- **决策人**: mayor（自行研究并决策，用户已确认「就是这种」）
- **相关**: `plans/offline-pos/implementation-plan.md`

## 背景

客户端 App（Android/鸿蒙/Windows）无法像后端一样每次提交直接全量上线：应用商店审核、用户更新、离线收银的账目正确性都要求稳定版谨慎放量。但小团队又要降低每次发版的构建、签名、changelog、打包负担。

## 决定

采用 **主干开发 + edge 持续部署 + stable 持续交付**：

1. **主干开发（trunk-based）**：小 PR、频繁合并 `main`；不做长期分支。
2. **edge 渠道自动持续部署**：`main` 每次 CI 通过自动构建 Android APK/AAB、Windows 安装包（鸿蒙 HAP 视环境），发布 GitHub Pre-release `edge-<YYYYMMDD-HHMM>-<sha>`，供内部/种子店安装。
3. **stable 渠道持续交付**：用 `release-please` + Conventional Commits 自动生成版本号与 changelog；打 `v*` tag 后，把 edge 已测试的同一产物提升为 stable Release，不重新编译。
4. **渠道分级**：`edge` → `beta` → `stable`；stable 需 GitHub Environment 人工审批。
5. **分阶段放量**：Android/鸿蒙商店 staged rollout；Windows 自动更新分波；保留上一版安装包用于回滚。
6. **Apple 与鸿蒙异步**：`build-apple.yml`、`build-harmony.yml` 为独立 workflow，由 `workflow_run` 在 `ci.yml` 成功后启动，非 required check，不阻塞主流程；按 commit SHA 追踪、不取消历史版本（详见 ADR-0005）。

## 理由

- 把重复劳动（构建、签名、版本、changelog、发布）自动化，人工只保留 stable 审批和商店上架确认。
- edge 每次自动出包能尽早暴露问题；stable 分阶段放量能控制收银场景的账目风险。
- 同一产物从 edge 提升到 stable，避免「发版时重新构建导致行为变化」。
- 不追求后端意义上的「每次提交直接全量生产」，因为客户端商店审核与用户更新不可控；这是客户端场景下对持续部署的正确落地。

## 后果与风险

- 需要维护分支保护、CI 门禁、签名 Secrets、渠道配置和回滚脚本。
- edge 渠道可能包含未完成功能；通过功能开关和 beta 标签控制，不把 edge 给普通门店。
- 商店审核时间不可控；stable 发布时间要预留审核窗口。
- 鸿蒙构建走独立的异步 `build-harmony.yml`（见 ADR-0005）；edge 仍只覆盖 Android/Windows，待签名与真机验收后再进入发布流程。

## 验证方式

- 每个 PR 必须有 `ci.yml` 绿；`main` 保护规则禁止直接推送。
- 每次 `edge` 发布必须可安装、可启动、能完成一单收银。
- 每次 stable 发布前：edge 至少稳定运行 3 天，无 P0/P1 缺陷；staged rollout 10%→50%→100%。
- 回滚演练：stable 发布后 24 小时内验证可回退到上一版。

## 参考

- GitHub Actions billing / GitHub-hosted runners 文档
- `release-please` / Conventional Commits
