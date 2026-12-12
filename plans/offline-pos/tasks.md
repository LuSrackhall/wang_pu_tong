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
updated_at: '2026-12-12T07:59:01Z'
created_beads_at: '2026-12-12T07:59:01Z'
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
```

## Created Beads

| Key | Kind | Bead ID | Title |
|---|---|---|---|
| phase0-spike | convoy | wpt-a61 | Phase 0：Flutter + 鸿蒙技术验证 |
| ledger-core | convoy | wpt-35z | Phase 1：事件账本核心 |
| single-device | convoy | wpt-e8q | Phase 2：单机档完整应用 |
| sync-topology | convoy | wpt-ew3 | Phase 3-4：同店多机与店主机 |
| platform-release | convoy | wpt-lrc | Phase 5：Windows 与发布 |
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
