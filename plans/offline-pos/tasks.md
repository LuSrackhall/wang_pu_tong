---
plan_slug: offline-pos
phase: tasks
rig: wang_pu_tong
rig_root: /Volumes/SSD980/dsh-safe/wang_pu_tong
artifact_root: /Volumes/SSD980/dsh-safe/wang_pu_tong/plans
requirements_file: /Volumes/SSD980/dsh-safe/wang_pu_tong/plans/offline-pos/requirements.md
implementation_plan_file: /Volumes/SSD980/dsh-safe/wang_pu_tong/plans/offline-pos/implementation-plan.md
status: created
created_at: '2026-12-12T07:35:00Z'
updated_at: '2026-12-14T02:00:00Z'
created_beads_at: '2026-12-13T05:52:35Z'
---

# Task Plan: 旺铺通（离线优先收银系统）第一版

执行顺序：**Phase 0 技术验证 → Phase 1 核心账本 → Phase 2 单机档 → Phase 3 同店多机 → Phase 4 店主机 → Phase 5 Windows / 发布**。

每个阶段结束后必须：CI 全绿、验收标准满足、产出 edge 包或阶段性报告，才进入下一阶段。Phase 0 是技术选型的唯一 go/no-go 门禁。

## Bead Creation Payload

```yaml
target_rig: wang_pu_tong
labels:
  - plan:offline-pos
convoys:
  - key: phase0-spike
    title: "Phase 0：Flutter + 鸿蒙技术验证"
    description: |
      安装并固定 Flutter 工具链，建立 monorepo 骨架和 CI 基线，在鸿蒙真机完成扫码 + SQLite + 局域网最小切片，产出 go/no-go 报告。
    labels:
      - phase:0
    metadata:
      gc.plan.phase: "0"
    beads:
      - key: env-bootstrap
        title: "初始化 Flutter monorepo 与开发工具链"
        type: task
        priority: P0
        description: |
          使用 fvm 固定 Flutter 版本，建立 Dart pub workspace（apps/pos_app、packages/ledger_core、packages/ledger_sqlite、tools/simulator），加入 analysis_options、lint、基础 .gitignore/.gitattributes 校验。
        acceptance_criteria:
          - flutter doctor 通过，Flutter 版本被 fvm 固定
          - dart pub get 在 workspace 根目录成功
          - flutter analyze 和空 dart test 可运行
          - 目录结构与 implementation-plan 一致
        files:
          - .fvmrc
          - pubspec.yaml
          - apps/pos_app/pubspec.yaml
          - packages/ledger_core/pubspec.yaml
          - packages/ledger_sqlite/pubspec.yaml
          - analysis_options.yaml
        verification:
          - fvm flutter doctor
          - dart pub get
          - flutter analyze
      - key: ci-baseline
        title: "建立 GitHub Actions CI 基线与发布骨架"
        type: task
        priority: P0
        description: |
          创建 ci.yml（Ubuntu + Windows）、edge.yml、release.yml、build-apple.yml（异步）、sim-nightly.yml 骨架；配置 Flutter/pub 缓存、concurrency、artifact 上传；记录分支保护与 GitHub Environment 设置。
        acceptance_criteria:
          - PR 触发 ci.yml，Ubuntu 与 Windows job 可运行
          - edge.yml 在 main push 时产出 edge Pre-release（可先用占位构建）
          - release.yml 支持 tag v* 触发并上传 artifact
          - build-apple.yml 使用 workflow_run 异步触发，不阻塞 ci
          - 分支保护文档写明 required checks
        files:
          - .github/workflows/ci.yml
          - .github/workflows/edge.yml
          - .github/workflows/release.yml
          - .github/workflows/build-apple.yml
          - .github/workflows/sim-nightly.yml
          - docs/ci.md
        verification:
          - gh workflow list
          - 在 PR 上观察 ci.yml 运行
      - key: spike-slice
        title: "鸿蒙真机最小切片：扫码 + SQLite + 局域网"
        type: task
        priority: P0
        description: |
          在 Android 与 HarmonyOS NEXT 真机实现同一最小切片：相机扫码 EAN-13/QR、扫码后写入 SQLite 事件、两台设备通过局域网交换事件；记录启动、帧率、内存、包体、扫码延迟、写入延迟、同步耗时。
        acceptance_criteria:
          - Android 与鸿蒙真机均可扫码并写入 SQLite
          - 两台设备可完成一次 1000 条事件的局域网同步
          - 记录完整实测数据（含设备型号、系统版本、Flutter-OH 版本）
          - 无崩溃/ANR，2 小时连续操作可复现
        files:
          - apps/pos_app/lib/spike/
          - packages/ledger_sqlite/lib/
          - docs/spikes/phase0-flutter-oh.md
        verification:
          - 真机运行记录
          - 实测数据表
          - 日志与截图归档
      - key: spike-report
        title: "Phase 0 go/no-go 决策报告"
        type: task
        priority: P0
        description: |
          汇总鸿蒙 spike 的实测数据，对照性能/包体门槛，给出「锁定 Flutter」或「切换 KMP/CMP / Kuikly」的决策；若切换，记录理由与后续迁移路径。
        acceptance_criteria:
          - 报告包含所有门槛指标与实测值对比
          - 明确 go/no-go 结论与依据
          - 结论同步到 docs/decisions/，并在 PR 描述中引用
        files:
          - docs/spikes/phase0-flutter-oh.md
          - docs/decisions/ADR-0004-phase0-spike-result.md
        dependencies:
          - env-bootstrap
          - spike-slice
        verification:
          - 报告评审通过
  - key: ledger-core
    title: "Phase 1：事件账本核心"
    description: |
      实现纯 Dart 的事件模型、SQLite 事件存储、投影、HLC、确定性模拟器和属性/黄金账目测试。
    labels:
      - phase:1
    metadata:
      gc.plan.phase: "1"
    beads:
      - key: event-model
        title: "事件模型与 HLC"
        type: task
        priority: P0
        description: |
          定义 DomainEvent 通用字段、事件类型（sale/return/stock/product/price/shift）、schema_version、UUIDv7 event_id、每设备 seq、HLC（物理时间 + 逻辑计数 + device_id 决胜），实现序列化/反序列化与版本兼容规则。
        acceptance_criteria:
          - 所有事件类型有明确 payload schema 与版本
          - HLC 可比较且跨设备确定性
          - 事件 ID 全局唯一，seq 单调递增
          - 单元测试覆盖序列化与边界情况
        files:
          - packages/ledger_core/lib/src/event.dart
          - packages/ledger_core/lib/src/hlc.dart
          - packages/ledger_core/test/event_test.dart
        verification:
          - dart test packages/ledger_core
      - key: sqlite-store
        title: "SQLite 事件存储与版本向量"
        type: task
        priority: P0
        description: |
          实现 append-only events 表、event_id 主键、UNIQUE(device_id, seq)、按 HLC/seq 查询、版本向量维护、导入批次表、快照表与数据库迁移机制。
        acceptance_criteria:
          - 重复 event_id 写入幂等
          - 版本向量可正确反映每设备最大 seq
          - 支持批量 append 与按向量查询缺失事件
          - 迁移脚本可重复执行且不丢数据
        files:
          - packages/ledger_sqlite/lib/src/event_store.dart
          - packages/ledger_sqlite/lib/src/migrations.dart
          - packages/ledger_sqlite/test/event_store_test.dart
        dependencies:
          - event-model
        verification:
          - dart test packages/ledger_sqlite
      - key: projections
        title: "投影引擎：商品、价格、库存、销售、班次"
        type: task
        priority: P0
        description: |
          实现从事件重放生成投影表：商品/价格历史、库存流水与当前库存、销售汇总、班次/日结；支持从零重建与快照恢复。
        acceptance_criteria:
          - 投影可从头重建且结果确定
          - 库存 = 初始 + Σ(入库 − 出库)，不存可变字段
          - 销售汇总正确区分收银/退货/冲正
          - 投影重建性能满足 1 万事件 ≤2s
        files:
          - packages/ledger_core/lib/src/projections/
          - packages/ledger_sqlite/lib/src/projection_store.dart
        dependencies:
          - event-model
          - sqlite-store
        verification:
          - dart test packages/ledger_core
      - key: simulator
        title: "确定性模拟器"
        type: task
        priority: P0
        description: |
          实现种子化模拟器：虚拟设备、虚拟时钟、网络延迟/丢包/乱序/重复/分区、设备崩溃与恢复、手工导出导入；输出 seed、操作日志、各设备事件集差异。
        acceptance_criteria:
          - 同一 seed 可完全复现
          - 支持 2～5 台设备、断网/分区/重复导入场景
          - 失败时输出可定位的最小化场景
          - CI 短跑可在 5 分钟内完成
        files:
          - tools/simulator/
          - packages/ledger_core/lib/src/simulation/
        dependencies:
          - event-model
          - sqlite-store
        verification:
          - dart run tools/simulator --seeds 100
      - key: ledger-tests
        title: "属性测试与黄金账目测试"
        type: task
        priority: P0
        description: |
          实现事件并集交换律/结合律/幂等属性测试、任意顺序重放投影一致、重复导入不重复计账、黄金账目测试（手工计算一天营业数据与投影比对）。
        acceptance_criteria:
          - 属性测试覆盖事件并集/幂等/重放确定性
          - 黄金账目测试覆盖收银/退货/库存/班次
          - 测试失败输出最小事件集
          - 覆盖率达标（行 ≥85%，核心分支 ≥75%）
        files:
          - packages/ledger_core/test/property/
          - packages/ledger_core/test/golden/
        dependencies:
          - projections
          - simulator
        verification:
          - dart test packages/ledger_core --coverage
  - key: single-device
    title: "Phase 2：单机档完整应用"
    description: |
      交付单机档可用的 Flutter 应用：商品、收银、退货、库存、日结、导入导出。
    labels:
      - phase:2
    metadata:
      gc.plan.phase: "2"
    beads:
      - key: app-shell
        title: "Flutter 应用壳与基础导航"
        type: task
        priority: P1
        description: |
          建立 POS 应用壳：Material 3 主题、大按钮/高对比度、Riverpod 状态管理、go_router 路由、设置/设备信息页、错误处理与日志。
        acceptance_criteria:
          - 应用可启动并显示首页
          - 导航结构覆盖收银、商品、库存、报表、设置
          - 无 Flutter 之外的核心业务逻辑
        files:
          - apps/pos_app/lib/main.dart
          - apps/pos_app/lib/app/
        dependencies:
          - env-bootstrap
        verification:
          - flutter analyze
          - flutter test
      - key: product-catalog
        title: "商品资料与价格管理"
        type: task
        priority: P1
        description: |
          商品建档、编辑、停用、改价；所有变更写事件；界面展示价格历史与操作人。
        acceptance_criteria:
          - 商品 CRUD 产生对应事件
          - 改价保留旧价与操作人
          - 离线可用，重启后数据不丢
        files:
          - apps/pos_app/lib/features/products/
        dependencies:
          - app-shell
          - projections
        verification:
          - flutter test
      - key: checkout
        title: "收银主流程"
        type: task
        priority: P1
        description: |
          扫码/手输条码、购物车、数量/价格调整（权限）、挂单/取单、支付方式记录、结账生成 sale.committed 事件、打印/小票接口预留。
        acceptance_criteria:
          - 断网可完成收银全流程
          - 未结单在重启/断电后不丢
          - 重复提交不重复计账
          - 支付方式与金额正确记录
        files:
          - apps/pos_app/lib/features/checkout/
        dependencies:
          - app-shell
          - product-catalog
          - event-model
        verification:
          - flutter test
          - 真机手动验收
      - key: returns
        title: "退货与冲正"
        type: task
        priority: P1
        description: |
          按原单退货、生成 return.committed；作废收银单生成 sale.voided；权限与原因留痕。
        acceptance_criteria:
          - 退货/冲正事件唯一且可追溯
          - 原单不可修改
          - 权限与原因记录完整
        files:
          - apps/pos_app/lib/features/returns/
        dependencies:
          - checkout
        verification:
          - flutter test
      - key: stock
        title: "库存出入库与盘点"
        type: task
        priority: P1
        description: |
          入库、出库、盘点事件录入；库存流水与投影视图；负库存标红提示。
        acceptance_criteria:
          - 出入库事件正确生成
          - 库存投影与流水一致
          - 负库存可见且可追溯
        files:
          - apps/pos_app/lib/features/stock/
        dependencies:
          - product-catalog
          - projections
        verification:
          - flutter test
      - key: reports
        title: "日结、班结与导出报表"
        type: task
        priority: P1
        description: |
          日结/班结/设备维度报表；支付方式汇总；差异清单；导出 CSV/JSON。
        acceptance_criteria:
          - 报表数字与事件投影一致
          - 可导出并人工核对
          - 班结包含现金差异
        files:
          - apps/pos_app/lib/features/reports/
        dependencies:
          - checkout
          - stock
        verification:
          - flutter test
      - key: import-export
        title: "导入导出与换机恢复"
        type: task
        priority: P1
        description: |
          全量/按时间范围导出；manifest + hash；导入幂等与批次报告；换机恢复流程。
        acceptance_criteria:
          - 同一批导入两次不重复计账
          - 导入报告列出数量/重复/冲突
          - 换机可完整恢复账本
        files:
          - apps/pos_app/lib/features/backup/
          - packages/ledger_core/lib/src/import_export/
        dependencies:
          - sqlite-store
          - projections
        verification:
          - dart test packages/ledger_core
  - key: sync-topology
    title: "Phase 3-4：同店多机与店主机"
    description: |
      设备配对、局域网同步协议、同步状态 UI、店主机角色与换机恢复。
    labels:
      - phase:3
    metadata:
      gc.plan.phase: "3"
    beads:
      - key: pairing
        title: "设备身份与配对"
        type: task
        priority: P1
        description: |
          设备 ID/密钥生成、二维码配对、mDNS 发现、手动 IP 兜底。
        acceptance_criteria:
          - 两台设备可通过二维码完成配对
          - 配对后自动发现（同局域网）
          - 配对信息持久化且可解除
        files:
          - apps/pos_app/lib/features/pairing/
          - packages/ledger_core/lib/src/device/
        dependencies:
          - event-model
        verification:
          - flutter test
          - 真机验收
      - key: sync-protocol
        title: "同步协议：Hello/向量/批次/快照"
        type: task
        priority: P1
        description: |
          实现 Hello 交换、版本向量差集、事件批量传输、Ack、快照回拉、断点续传与错误处理；协议层与传输层解耦。
        acceptance_criteria:
          - 双机 1000 条事件同步 ≤5s
          - 重复/乱序事件不破坏账目
          - 快照恢复正确
          - 协议版本不兼容时有明确错误
        files:
          - packages/ledger_core/lib/src/sync/
          - apps/pos_app/lib/services/sync/
        dependencies:
          - sqlite-store
          - simulator
        verification:
          - dart test packages/ledger_core
          - 模拟器长跑
      - key: sync-ui
        title: "同步状态与数据新鲜度 UI"
        type: task
        priority: P1
        description: |
          展示每台对端最后同步时间、链路状态、数据新鲜度；手动同步按钮；不显示全局假在线状态。
        acceptance_criteria:
          - 每个 peer 独立显示状态
          - 断网/恢复时状态正确变化
          - 用户可手动触发同步
        files:
          - apps/pos_app/lib/features/sync/
        dependencies:
          - app-shell
          - pairing
          - sync-protocol
        verification:
          - flutter test
      - key: sync-integration
        title: "多设备同步集成测试"
        type: task
        priority: P1
        description: |
          用确定性模拟器与 Android 模拟器覆盖 2～3 台设备断网、乱序、重复导入、崩溃恢复场景；验证账目一致。
        acceptance_criteria:
          - 多设备模拟场景全部通过
          - 账目核对报告无差异
          - 失败场景保留 seed 与复现步骤
        files:
          - packages/ledger_core/test/sync/
          - .github/workflows/ci.yml
        dependencies:
          - sync-protocol
          - ledger-tests
        verification:
          - dart test packages/ledger_core
      - key: hub-role
        title: "店主机角色与配置"
        type: task
        priority: P2
        description: |
          StoreConfig 增加 hub 模式与 store_host 角色；店主机发现/被连接；终端配置。
        acceptance_criteria:
          - 一台设备可切换为店主机
          - 终端可发现并连接店主机
          - 角色配置持久化
        files:
          - packages/ledger_core/lib/src/store_config.dart
          - apps/pos_app/lib/features/settings/
        dependencies:
          - sync-protocol
        verification:
          - flutter test
      - key: hub-sync
        title: "店主机全量账本与终端同步"
        type: task
        priority: P2
        description: |
          店主机持有全量账本；终端只与店主机同步；店主机断网时店内仍可同步；数据不依赖员工手机。
        acceptance_criteria:
          - 终端换机/离职不丢店铺数据
          - 店主机断网时终端仍可收银并同步到店主机
          - 店主机恢复后数据完整
        files:
          - apps/pos_app/lib/services/hub/
        dependencies:
          - hub-role
        verification:
          - 真机/模拟器验收
      - key: hub-recovery
        title: "店主机备份与换机恢复"
        type: task
        priority: P2
        description: |
          店主机全量导出、备份文件、换机恢复流程；新店主机从备份恢复后接管终端。
        acceptance_criteria:
          - 备份/恢复后账本一致
          - 终端可切换到新店主机
          - 恢复过程有校验与报告
        files:
          - apps/pos_app/lib/features/backup/
        dependencies:
          - hub-sync
          - import-export
        verification:
          - 手动恢复演练
  - key: platform-release
    title: "Phase 5：Windows 与发布"
    description: |
      Windows 桌面适配、POS 外设接入、发布流水线与商店发布准备。
    labels:
      - phase:5
    metadata:
      gc.plan.phase: "5"
    beads:
      - key: windows-build
        title: "Flutter Windows 构建与安装包"
        type: task
        priority: P2
        description: |
          Windows runner 构建、MSIX/Inno Setup 安装包、自动更新通道、窗口/托盘/快捷键适配。
        acceptance_criteria:
          - Windows release 可安装并启动
          - 安装包进入 GitHub Release
          - 自动更新可切换到 edge/stable 渠道
        files:
          - apps/pos_app/windows/
          - .github/workflows/build-windows.yml
        dependencies:
          - app-shell
        verification:
          - windows-latest CI
      - key: windows-hardware
        title: "Windows POS 外设接入"
        type: task
        priority: P2
        description: |
          USB 扫码枪（HID/串口）、ESC/POS 小票打印、钱箱、客显；硬件抽象层与手工验收清单。
        acceptance_criteria:
          - 扫码枪可输入条码
          - 小票打印正常
          - 钱箱可通过打印指令打开
          - 客显/多窗口方案评估完成
        files:
          - apps/pos_app/lib/platform/windows/
          - docs/hardware/windows-pos.md
        dependencies:
          - windows-build
          - checkout
        verification:
          - 真机硬件验收
      - key: release-pipeline
        title: "发布流水线：edge/stable 与版本管理"
        type: task
        priority: P2
        description: |
          release-please + Conventional Commits、edge 自动发布、stable 审批提升、签名 Secrets、分阶段放量与回滚文档。
        acceptance_criteria:
          - main 自动产出 edge Pre-release
          - tag v* 产出 stable Release
          - 版本号/changelog 自动生成
          - 回滚流程演练通过
        files:
          - .github/workflows/edge.yml
          - .github/workflows/release.yml
          - docs/release.md
        dependencies:
          - ci-baseline
        verification:
          - 发布演练
  - key: feedback-channel
    title: "Phase 6：用户反馈渠道"
    description: |
      应用内意见反馈入口、自动诊断包、复制/分享导出，以及 GitHub Issue 模板与分诊规则；不依赖服务端，不采集账目明细。
    labels:
      - phase:6
    metadata:
      gc.plan.phase: "6"
    beads:
      - key: feedback-diagnostics
        title: "反馈诊断采集与反馈包模型"
        type: task
        priority: P1
        description: |
          实现反馈领域模型与诊断采集：应用/构建信息、设备与系统信息（型号 best-effort）、店铺身份短哈希、拓扑与角色、同步状态摘要、账本统计、脱敏日志，并生成 Markdown 反馈包。
        acceptance_criteria:
          - 诊断模型字段稳定，包含 AppInfo.buildCommit/buildTimestamp
          - 设备型号可获取时自动采集（Android/Windows），不可得时降级为未知
          - store_id/device_id 只输出 SHA-256 前 12 位
          - 诊断包不包含金额、商品名、顾客信息、密钥与完整 store_id
          - 单元测试覆盖采集、脱敏与 Markdown 渲染
        files:
          - apps/pos_app/lib/features/feedback/domain/feedback_models.dart
          - apps/pos_app/lib/features/feedback/data/feedback_diagnostics_collector.dart
          - apps/pos_app/lib/app/app_info.dart
          - apps/pos_app/lib/app/device/device_info.dart
          - apps/pos_app/test/features/feedback/
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
      - key: feedback-ui
        title: "意见反馈页与分享导出"
        type: task
        priority: P1
        description: |
          新增设置入口与反馈页：类型选择、描述必填、联系方式可选、诊断信息预览开关；支持复制、系统分享、保存 Markdown，分享不可用时回退剪贴板。
        acceptance_criteria:
          - 设置页出现「意见反馈」入口并可进入 /settings/feedback
          - 描述为空时不可提交（按钮禁用）
          - 诊断信息默认附带，可关闭并预览
          - 复制成功有提示；share_plus 不可用时回退剪贴板
          - widget 测试覆盖入口、表单校验、诊断开关与复制
        files:
          - apps/pos_app/lib/features/feedback/feedback_page.dart
          - apps/pos_app/lib/features/feedback/data/feedback_export_service.dart
          - apps/pos_app/lib/features/settings/settings_page.dart
          - apps/pos_app/lib/app/router.dart
          - apps/pos_app/test/features/feedback/
        dependencies:
          - feedback-diagnostics
        verification:
          - fvm flutter test apps/pos_app
      - key: feedback-github-docs
        title: "GitHub 反馈模板、分诊规则与文档"
        type: task
        priority: P2
        description: |
          新增 Issue Form 模板与反馈流程文档，定义外部反馈到 GitHub issue 的整理规范；提供 github-issue-triage 的 triage rubric；编写 ADR-0006。
        acceptance_criteria:
          - .github/ISSUE_TEMPLATE/user_feedback.yml 为有效 Issue Form，含类型/描述/复现步骤/诊断信息/联系方式
          - docs/feedback.md 描述反馈渠道流程与隐私边界
          - docs/feedback/triage-rubric.md 覆盖 verdict/priority 映射与 needs_info 判定
          - docs/decisions/ADR-0006-feedback-channel.md 记录无服务端、本地导出、人工转 issue 的决策
        files:
          - .github/ISSUE_TEMPLATE/user_feedback.yml
          - docs/feedback.md
          - docs/feedback/triage-rubric.md
          - docs/decisions/ADR-0006-feedback-channel.md
        verification:
          - python3 -c "import yaml, pathlib; yaml.safe_load(pathlib.Path('.github/ISSUE_TEMPLATE/user_feedback.yml').read_text())"
      - key: feedback-build-metadata
        title: "构建元数据注入（版本/提交/时间）"
        type: task
        priority: P2
        description: |
          在 Android/Apple/HarmonyOS/Windows 构建中统一注入 GC_APP_VERSION、GC_BUILD_COMMIT、GC_BUILD_TIMESTAMP，保证反馈包与关于页信息准确。
        acceptance_criteria:
          - edge.yml Android 构建传入三个 dart-define，提交来源为 HEAD_SHA
          - build-apple.yml 与 build-harmony.yml 同样注入
          - build-windows.yml 保持已有注入且无回归
          - 各 workflow 均含 GC_BUILD_COMMIT 且 actionlint 通过
        files:
          - .github/workflows/edge.yml
          - .github/workflows/build-apple.yml
          - .github/workflows/build-harmony.yml
          - .github/workflows/build-windows.yml
        verification:
          - go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/*.yml
          - bash tools/ci/check-workflow-sha.sh
  - key: feedback-polish
    title: "Phase 6.1：反馈入口打磨"
    description: |
      补齐图片附件、反馈类型、交互文案与完整预览，修复设备型号采集阻塞，使反馈入口达到可交付体验。
    labels:
      - phase:6.1
    metadata:
      gc.plan.phase: "6.1"
    beads:
      - key: feedback-polish-entry
        title: "反馈入口打磨：图片附件、类型与文案"
        type: task
        priority: P1
        description: |
          反馈页增加图片附件（相册/文件选择、最多 3 张、预览与删除、随分享/导出携带）；反馈类型补齐问题/建议/使用咨询/其他；主按钮改为「发送反馈」，「保存 Markdown」改为「导出反馈包」；增加完整反馈包预览；设备型号采集异步化，避免设置页首开阻塞。
        acceptance_criteria:
          - 支持从相册/文件选择添加最多 3 张图片，可预览与删除；不支持的平台有明确提示
          - 系统分享与导出反馈包携带图片附件；保存时在 Markdown 旁写入附件副本
          - 反馈类型包含问题、建议、使用咨询、其他四类
          - 主按钮「发送反馈」，次要「复制」，「保存 Markdown」改为「导出反馈包」
          - 完整反馈包预览包含最近日志与附件清单
          - DeviceInfo 设备型号采集改为异步，设置页不再同步执行平台命令
          - 单元/widget 测试覆盖新行为；docs/feedback.md 与 ADR-0006 同步更新
        files:
          - apps/pos_app/lib/features/feedback/domain/feedback_models.dart
          - apps/pos_app/lib/features/feedback/data/feedback_export_service.dart
          - apps/pos_app/lib/features/feedback/feedback_page.dart
          - apps/pos_app/lib/app/device/device_info.dart
          - apps/pos_app/test/features/feedback/
          - docs/feedback.md
          - docs/decisions/ADR-0006-feedback-channel.md
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
  - key: feedback-loop
    title: "Phase 7：反馈闭环"
    description: |
      为反馈建立唯一编号与本地「我的反馈」记录，按编号查询 GitHub Issue 状态；提供单命令 Issue 建档工具与公开 Issue 隐私约束，形成可追溯、可验证的反馈闭环。
    labels:
      - phase:7
    metadata:
      gc.plan.phase: "7"
    beads:
      - key: feedback-loop-core
        title: "反馈编号、本地历史与 GitHub 状态查询"
        type: task
        priority: P1
        description: |
          为每条反馈生成唯一编号（WPT-FB-YYYYMMDD-XXXXXX），反馈包输出机器可读 frontmatter 与可见编号；新增本地「我的反馈」历史存储（最多 100 条、按编号 upsert、损坏回退）；新增 GitHub Issue 状态查询源（按编号搜索公开仓库，映射未录入/已受理/处理中/已修复/已关闭，超时与错误可控）。
        acceptance_criteria:
          - generateFeedbackId 输出 WPT-FB-YYYYMMDD-XXXXXX 格式，测试可注入时间与随机源
          - FeedbackPackage.toMarkdown 包含 feedback_id、feedback_kind、created_at、app_version、platform frontmatter 与可见反馈编号
          - toIssueMarkdown 不包含联系方式
          - FileFeedbackHistoryStore 完成 JSON roundtrip、按编号 upsert、最多 100 条、损坏文件回退空表
          - GitHubFeedbackStatusSource 可解析 not found / open / closed completed / closed not_planned 与 status:* 标签，HttpClient 可注入、8 秒超时
          - 单元测试覆盖以上行为；fvm flutter test apps/pos_app 通过
        files:
          - apps/pos_app/lib/features/feedback/domain/feedback_models.dart
          - apps/pos_app/lib/features/feedback/domain/feedback_status.dart
          - apps/pos_app/lib/features/feedback/data/feedback_history_store.dart
          - apps/pos_app/lib/features/feedback/data/feedback_status_source.dart
          - apps/pos_app/test/features/feedback/
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
      - key: feedback-loop-ui
        title: "我的反馈页与反馈状态展示"
        type: task
        priority: P1
        description: |
          反馈页进入时生成并展示反馈编号，发送/复制/导出成功后写入本地历史；新增「我的反馈」页面（/settings/feedback/history），展示编号、类型、摘要、状态 chip、Issue 编号与更新时间，支持单条与全部刷新，离线时展示缓存状态与提示；设置入口同步文案。
        acceptance_criteria:
          - 反馈页展示本次反馈编号，成功导出路径后本地历史出现对应记录
          - 我的反馈页按时间倒序展示记录，包含编号、类型、摘要、状态与 Issue 编号
          - 支持单条刷新与全部刷新；未录入/已受理/处理中/已修复/已关闭状态均可展示
          - 离线或查询失败时展示缓存状态和友好提示，不影响已有记录
          - 空态、删除/无记录场景有明确说明；widget 测试覆盖主要状态
        files:
          - apps/pos_app/lib/features/feedback/feedback_page.dart
          - apps/pos_app/lib/features/feedback/feedback_history_page.dart
          - apps/pos_app/lib/features/settings/settings_page.dart
          - apps/pos_app/lib/app/router.dart
          - apps/pos_app/test/features/feedback/
        dependencies:
          - feedback-loop-core
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
      - key: feedback-loop-process
        title: "Issue 建档工具、模板隐私与闭环文档"
        type: task
        priority: P1
        description: |
          提供 tools/feedback/file_issue.sh 从导出反馈包一键创建 GitHub Issue（标题含反馈编号、正文去除联系方式、自动标签）；Issue 模板增加反馈编号字段并禁止联系方式字段；扩展 CI 静态检查与脚本自测；更新 docs/feedback.md、triage-rubric.md 与 ADR-0007。
        acceptance_criteria:
          - file_issue.sh 支持 --dry-run 与 --repo，解析 frontmatter，标题为 [反馈] <编号> <摘要>，标签 source:user-feedback｜用户反馈来源、needs-triage｜待分诊
          - 脚本从正文移除联系方式行，dry-run 输出不含联系方式
          - 模板包含 feedback-id 输入，不再包含 contact 输入
          - tools/ci/check-feedback-template.sh 新增 feedback-id 存在与 contact 禁入断言并通过
          - CI Ubuntu job 执行 tools/feedback/test_file_issue.sh 且通过
          - docs/feedback.md 增加反馈闭环/我的反馈/状态含义；ADR-0007 记录决策
        files:
          - .github/ISSUE_TEMPLATE/user_feedback.yml
          - tools/feedback/file_issue.sh
          - tools/feedback/test_file_issue.sh
          - tools/ci/check-feedback-template.sh
          - .github/workflows/ci.yml
          - docs/feedback.md
          - docs/feedback/triage-rubric.md
          - docs/decisions/ADR-0007-feedback-loop.md
        verification:
          - bash tools/ci/check-feedback-template.sh
          - bash tools/feedback/test_file_issue.sh
          - go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/*.yml
  - key: feedback-relay
    title: "Phase 8：反馈中继与在线提交"
    description: |
      新增 Cloudflare Worker 反馈中继与 App「在线提交」，让老板无需 GitHub 账号即可把反馈自动送入 GitHub Issue 队列；中继不可用时保留手动分享路径。
    labels:
      - phase:8
    metadata:
      gc.plan.phase: "8"
    beads:
      - key: feedback-relay-worker
        title: "Cloudflare Worker 反馈中继服务"
        type: task
        priority: P1
        description: |
          新增 services/feedback_relay Worker：POST /v1/feedback 校验反馈编号/类型/描述/正文大小，使用服务端 GitHub PAT 创建 Issue（标签 source:user-feedback｜用户反馈来源、needs-triage｜待分诊），GET /health；不记录正文与联系方式。提供 Node 单元测试、wrangler 配置与 tools/feedback/deploy_relay.sh 部署脚本（支持 --dry-run 与 secret 写入）。
        acceptance_criteria:
          - Worker 接收合法反馈并返回 issue_number/issue_url；非法编号/空描述/超大正文返回 4xx
          - 标题为 [反馈] <编号> <摘要>，标签为 source:user-feedback｜用户反馈来源、needs-triage｜待分诊，正文使用公开版 Markdown 且不含联系方式
          - GET /health 可用；不打印请求正文或 token
          - node --test services/feedback_relay/test/*.test.js 通过
          - deploy_relay.sh 支持 --dry-run，部署时写入 GITHUB_TOKEN 与 APP_TOKEN Secret
        files:
          - services/feedback_relay/wrangler.toml
          - services/feedback_relay/src/index.js
          - services/feedback_relay/test/worker.test.js
          - services/feedback_relay/package.json
          - tools/feedback/deploy_relay.sh
        verification:
          - node --test services/feedback_relay/test/*.test.js
      - key: feedback-relay-app
        title: "App 在线提交与失败回退"
        type: task
        priority: P1
        description: |
          新增 FeedbackRelayClient（HTTP，端点/令牌来自 GC_FEEDBACK_RELAY_URL/GC_FEEDBACK_RELAY_TOKEN，10 秒超时）；反馈页在中继可用时显示「在线提交」，成功后写入 Issue 编号/URL 与 accepted 状态，失败或未配置时保留发送反馈/复制/导出并提示原因；构建工作流注入可选配置。
        acceptance_criteria:
          - 未配置端点时在线提交按钮隐藏，原有手动路径不受影响
          - 配置端点后在线提交发送公开版 Markdown 并解析 issue_number/issue_url
          - 提交成功写本地历史（状态 accepted/Issue 编号），失败保留本地记录并提示手动分享
          - 超时、HTTP 错误、非法响应均有测试覆盖
          - edge/windows/apple/harmony 构建支持可选 GC_FEEDBACK_RELAY_URL/TOKEN 注入
        files:
          - apps/pos_app/lib/features/feedback/data/feedback_relay_client.dart
          - apps/pos_app/lib/features/feedback/application/feedback_relay_providers.dart
          - apps/pos_app/lib/features/feedback/feedback_page.dart
          - apps/pos_app/lib/features/feedback/feedback_history_page.dart
          - apps/pos_app/test/features/feedback/
          - .github/workflows/edge.yml
          - .github/workflows/build-windows.yml
          - .github/workflows/build-apple.yml
          - .github/workflows/build-harmony.yml
        dependencies:
          - feedback-relay-worker
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
      - key: feedback-relay-ops-docs
        title: "中继部署流水线、文档与 ADR"
        type: task
        priority: P1
        description: |
          新增 deploy-feedback-relay.yml（GitHub Actions，从仓库 Secrets 读取 Cloudflare API Token/Account ID/GitHub PAT/App Token），编写 docs/feedback-relay.md 与 ADR-0008，覆盖 Cloudflare 注册、部署、Secret 配置、成本边界与回滚；补充 CI 校验。
        acceptance_criteria:
          - deploy-feedback-relay.yml 支持 workflow_dispatch 与 services/feedback_relay 变更触发，不在日志打印 token
          - docs/feedback-relay.md 覆盖 Cloudflare 免费计划注册、Workers 创建、GitHub 四个 Secrets、Worker Secrets、部署与回滚
          - ADR-0008 记录中继架构、免费计划成本边界、token 边界与隐私取舍
          - actionlint 通过，文档链接与命令可执行
        files:
          - .github/workflows/deploy-feedback-relay.yml
          - docs/feedback-relay.md
          - docs/decisions/ADR-0008-feedback-relay.md
          - docs/feedback.md
        dependencies:
          - feedback-relay-worker
        verification:
          - go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/*.yml
  - key: feedback-images
    title: "Phase 9：反馈图片完整传递"
    description: |
      修复反馈图片丢失：ZIP 反馈包、预览缩略图、分享/导出完整图文、在线提交通过 GitHub Release 附件携带图片，并移除复制按钮。
    labels:
      - phase:9
    metadata:
      gc.plan.phase: "9"
    beads:
      - key: feedback-images-bundle
        title: "反馈 ZIP 包、预览缩略图与分享导出"
        type: task
        priority: P1
        description: |
          新增 ZIP 反馈包（feedback.md + attachments），发送反馈分享单一 ZIP 文件而不是只发图片；导出反馈包保存 ZIP；完整预览显示实际缩略图；移除复制按钮，完整图文统一走发送反馈/导出反馈包。
        acceptance_criteria:
          - 发送反馈生成并分享一个 ZIP（含 feedback.md 与全部图片），分享内容不再只有图片
          - 导出反馈包保存 ZIP，内含 Markdown 与图片；桌面端保存成功后提示路径
          - 完整反馈包预览显示图片缩略图与名称，不只显示名称字符串
          - 移除复制按钮，完整图文统一走发送反馈/导出反馈包
          - widget/单元测试覆盖 ZIP 内容、分享调用、预览缩略图与复制按钮不存在
        files:
          - apps/pos_app/pubspec.yaml
          - apps/pos_app/lib/features/feedback/data/feedback_export_service.dart
          - apps/pos_app/lib/features/feedback/feedback_page.dart
          - apps/pos_app/test/features/feedback/
        verification:
          - fvm flutter analyze
          - fvm flutter test apps/pos_app
      - key: feedback-images-relay
        title: "在线提交图片与 GitHub Release 附件"
        type: task
        priority: P1
        description: |
          App 在线提交时读取图片并随请求发送 base64；Worker 创建/复用 feedback-assets Release，通过 uploads.github.com 上传图片资产，Issue 正文嵌入图片链接；上传失败返回明确错误并引导手动发送/导出。
        acceptance_criteria:
          - FeedbackRelayClient.buildPayload 包含 images（name/mime_type/data_base64），最多 3 张且有大小限制
          - Worker 创建/复用 GitHub Release feedback-assets 并上传图片，Issue body 含图片 Markdown 链接与附件清单
          - 图片上传失败返回 image_upload_failed，不创建缺图 Issue
          - Node 单元测试覆盖无图/有图/Release 复用/上传失败；Dart 测试覆盖 images payload
          - docs/feedback-relay.md 与 ADR-0009 更新（PAT 需 Contents: Read and write，图片公开存储）
        files:
          - apps/pos_app/lib/features/feedback/data/feedback_relay_client.dart
          - apps/pos_app/test/features/feedback/feedback_relay_client_test.dart
          - services/feedback_relay/src/index.js
          - services/feedback_relay/test/worker.test.js
          - docs/feedback-relay.md
          - docs/decisions/ADR-0009-feedback-images.md
        dependencies:
          - feedback-images-bundle
        verification:
          - node --test services/feedback_relay/test/*.test.js
          - fvm flutter test apps/pos_app
      - key: feedback-images-docs
        title: "反馈图片链路文档与验证"
        type: task
        priority: P1
        description: |
          更新 docs/feedback.md 与反馈模板说明：图片会在发送/导出 ZIP 中完整提供、在线提交通过公开 GitHub Release 附件存储；复制功能已移除，完整图文统一走发送反馈/导出反馈包；补充预览/发送/导出/在线提交路径的验收清单与隐私提醒。
        acceptance_criteria:
          - docs/feedback.md 覆盖预览/发送/导出/在线提交路径的图片行为，并说明复制按钮已移除
          - Issue 模板与分诊规则说明图片附件链接属于公开内容，用户需先脱敏
          - 验收清单可在 Windows/Android 各执行一次，无「只发图片」或「缺图 Issue」
        files:
          - docs/feedback.md
          - docs/feedback/triage-rubric.md
          - .github/ISSUE_TEMPLATE/user_feedback.yml
        dependencies:
          - feedback-images-relay
        verification:
          - bash tools/ci/check-feedback-template.sh
```

## Created Beads

| Key | Kind | Bead ID | Title |
|---|---|---|---|
| phase0-spike | convoy | wpt-a61 | Phase 0：Flutter + 鸿蒙技术验证 |
| ledger-core | convoy | wpt-35z | Phase 1：事件账本核心 |
| single-device | convoy | wpt-e8q | Phase 2：单机档完整应用 |
| sync-topology | convoy | wpt-ew3 | Phase 3-4：同店多机与店主机 |
| platform-release | convoy | wpt-lrc | Phase 5：Windows 与发布 |
| feedback-channel | convoy | wpt-p6k4 | Phase 6：用户反馈渠道 |
| feedback-polish | convoy | wpt-j1ls | Phase 6.1：反馈入口打磨 |
| env-bootstrap | bead | wpt-wfe | 初始化 Flutter monorepo 与开发工具链 |
| ci-baseline | bead | wpt-coo | 建立 GitHub Actions CI 基线与发布骨架 |
| spike-slice | bead | wpt-6hn | 鸿蒙真机最小切片：扫码 + SQLite + 局域网 |
| spike-report | bead | wpt-kn6 | Phase 0 go/no-go 决策报告 |
| event-model | bead | wpt-2d0 | 事件模型与 HLC |
| sqlite-store | bead | wpt-gff | SQLite 事件存储与版本向量 |
| projections | bead | wpt-i8r | 投影引擎：商品、价格、库存、销售、班次 |
| simulator | bead | wpt-t4w | 确定性模拟器 |
| ledger-tests | bead | wpt-28u | 属性测试与黄金账目测试 |
| app-shell | bead | wpt-b1p | Flutter 应用壳与基础导航 |
| product-catalog | bead | wpt-rjp | 商品资料与价格管理 |
| checkout | bead | wpt-9jr | 收银主流程 |
| returns | bead | wpt-2ln | 退货与冲正 |
| stock | bead | wpt-4zp | 库存出入库与盘点 |
| reports | bead | wpt-hrf | 日结、班结与导出报表 |
| import-export | bead | wpt-35g | 导入导出与换机恢复 |
| pairing | bead | wpt-3og | 设备身份与配对 |
| sync-protocol | bead | wpt-0x6 | 同步协议：Hello/向量/批次/快照 |
| sync-ui | bead | wpt-kl4 | 同步状态与数据新鲜度 UI |
| sync-integration | bead | wpt-6ow | 多设备同步集成测试 |
| hub-role | bead | wpt-04m | 店主机角色与配置 |
| hub-sync | bead | wpt-d5h | 店主机全量账本与终端同步 |
| hub-recovery | bead | wpt-dew | 店主机备份与换机恢复 |
| windows-build | bead | wpt-cxb | Flutter Windows 构建与安装包 |
| windows-hardware | bead | wpt-g36 | Windows POS 外设接入 |
| release-pipeline | bead | wpt-25d | 发布流水线：edge/stable 与版本管理 |
| feedback-diagnostics | bead | wpt-470l | 反馈诊断采集与反馈包模型 |
| feedback-ui | bead | wpt-3fxe | 意见反馈页与分享导出 |
| feedback-github-docs | bead | wpt-s3lk | GitHub 反馈模板、分诊规则与文档 |
| feedback-build-metadata | bead | wpt-ccoq | 构建元数据注入（版本/提交/时间） |
| feedback-polish-entry | bead | wpt-gt9h | 反馈入口打磨：图片附件、类型与文案 |
| feedback-loop | convoy | wpt-yic7 | Phase 7：反馈闭环 |
| feedback-loop-core | bead | wpt-of0q | 反馈编号、本地历史与 GitHub 状态查询 |
| feedback-loop-ui | bead | wpt-5qde | 我的反馈页与反馈状态展示 |
| feedback-loop-process | bead | wpt-qo9a | Issue 建档工具、模板隐私与闭环文档 |
| feedback-relay | convoy | wpt-n14x | Phase 8：反馈中继与在线提交 |
| feedback-relay-worker | bead | wpt-87mb | Cloudflare Worker 反馈中继服务 |
| feedback-relay-app | bead | wpt-29un | App 在线提交与失败回退 |
| feedback-relay-ops-docs | bead | wpt-n2r4 | 中继部署流水线、文档与 ADR |
| feedback-images | convoy | wpt-ffg6 | Phase 9：反馈图片完整传递 |
| feedback-images-bundle | bead | wpt-n5sl | 反馈 ZIP 包、预览缩略图与分享导出 |
| feedback-images-relay | bead | wpt-u26o | 在线提交图片与 GitHub Release 附件 |
| feedback-images-docs | bead | wpt-xhc8 | 反馈图片链路文档与验证 |
