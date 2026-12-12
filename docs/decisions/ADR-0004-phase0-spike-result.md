# ADR-0004: Phase 0 鸿蒙 Spike 结果与 go/no-go 决策

- **状态**: Conditional Go（条件性通过，待真机验收）
- **日期**: 2026-12-12
- **决策人**: wang_pu_tong 实现工作流（自主执行）
- **相关**: `docs/spikes/phase0-flutter-oh.md`、`docs/decisions/ADR-0001-tech-stack-and-license.md`、`plans/offline-pos/requirements.md`

## 背景

Phase 0 是旺铺通第一版技术选型的唯一 go/no-go 门禁：在 Android 与 HarmonyOS NEXT 真机完成「扫码 + SQLite + 局域网」最小切片，并对照 ADR-0001 的性能与包体门槛。全部达标则锁定 Flutter + Flutter-OH；不达标再评估 KMP/CMP 或 Kuikly 备选。

本报告汇总 `docs/spikes/phase0-flutter-oh.md` 的实测数据。**当前执行环境没有 Android/鸿蒙真机**：spike 代码、测量工具与数据表模板已完成，但设备实测值无法产生。本报告不编造任何实测数据，下表中所有设备指标均标注为 pending。

## 证据与数据状态

| 证据 | 状态 | 说明 |
| --- | --- | --- |
| Spike 代码与测量工具（`apps/pos_app/lib/spike/`、`packages/ledger_sqlite/`） | 已完成 | 覆盖扫码、事件写入、双机同步、指标采集与 2 小时浸泡模式，测量口径见 `docs/spikes/phase0-flutter-oh.md` |
| 自动化测试（`dart test packages/ledger_sqlite`） | 通过（非真机） | 1000 条事件双机同步在本机回环约 0.4–0.9 秒，仅证明同步协议与存储实现正确，不作为设备性能证据 |
| Android 真机实测 | pending | 本执行环境没有 Android 真机 |
| HarmonyOS NEXT 真机实测 | pending | 本执行环境没有鸿蒙真机 |
| 2 小时连续操作稳定性 | pending | 需真机执行浸泡与人工路径验收 |

## 门槛指标与实测值对比

| 指标 | 门槛（ADR-0001） | Android 实测值 | HarmonyOS NEXT 实测值 | 状态 |
| --- | --- | --- | --- | --- |
| 设备型号 / 系统版本 / Flutter(-OH) 版本 | 记录完整 | 待真机填写 | 待真机填写 | pending |
| 冷启动（进程启动→首帧） | ≤ 2000 ms | 待真机填写 | 待真机填写 | pending |
| 列表 / 动画 FPS | ≥ 58 fps | 待真机填写 | 待真机填写 | pending |
| 内存峰值 | ≤ 200 MB | 待真机填写 | 待真机填写 | pending |
| 扫码成功率 | ≥ 98% | 待真机填写 | 待真机填写 | pending |
| 扫码中位识别延迟 | ≤ 300 ms | 待真机填写 | 待真机填写 | pending |
| 单事件 SQLite 写入 | ≤ 50 ms | 待真机填写 | 待真机填写 | pending |
| 双机 1000 条事件局域网同步 | ≤ 5000 ms | 待真机填写 | 待真机填写 | pending |
| Release APK 包体（Android arm64） | ≤ 40 MB | 待真机填写 | — | pending |
| Release HAP 包体（HarmonyOS NEXT） | ≤ 50 MB | — | 待真机填写 | pending |
| 1 万条事件投影重建 | ≤ 2000 ms | 不适用（投影在 Phase 1 实现，Phase 1 验收） | 不适用（同左） | 本阶段不适用 |
| 2 小时连续操作 | 无崩溃 / 无 ANR | 待真机填写 | 待真机填写 | pending |

**当前验收状态：pending。尚无任何真机实测值，不能宣告 Phase 0 通过。**

## 决定

**Conditional Go（条件性通过）：暂定锁定 Flutter + Dart / Flutter-OH 技术路线，最终 go/no-go 取决于真机验收结果。**

判定规则：

1. 全部门槛指标在至少一台目标 Android 中端机与一台 HarmonyOS NEXT 真机上达标 → **Go：正式锁定 Flutter**，进入 Phase 1。
2. 任一关键指标未达标，且无法通过工程手段（资源瘦身、ABI 拆分、SQLite 调优、插件替换等）在复测中拉回门槛 → **No-Go：启动备选评估**（顺序见下文迁移路径）。
3. 数据不完整（缺少任一平台或任一必测项）→ 保持 **pending**，不得宣告 Pass；纯 Dart 核心包（`ledger_core`）等不依赖平台能力的离线工作可先行。

关键指标：扫码成功率与延迟、单事件 SQLite 写入、双机 1000 条同步、包体、冷启动、FPS、内存峰值、2 小时稳定性。

## 理由

- 架构可行性已有工程证据：纯 Dart 事件账本与 SQLite 存储可独立测试；1000 条事件双机同步协议在本机回环通过（0.4–0.9 秒），说明协议与数据结构成立。
- Spike 已覆盖扫码、SQLite 写入、局域网同步、指标采集的完整路径，真机执行所需的代码与测量口径已就绪。
- 当前没有任何证据表明 Flutter-OH 在目标设备上达不到门槛，但同样没有证据表明达标；因此只能是条件性通过，不能宣告最终 Go。
- 这符合项目「没有真机数据不得编造、明确标注 pending」的约定，也避免在无数据情况下过早否定已经完成的技术验证。

## 后果与风险

- 在真机验收完成前，不得对外宣称鸿蒙适配成功，也不得将平台相关能力（相机扫码、HAP 打包、鸿蒙 SQLite FFI）视为已验证。
- 若真机数据长期无法取得，Phase 1 的纯 Dart 核心工作可继续，但 Phase 2 起的平台交付应等待验收结论。
- Spike 代码是验证原型，不作为生产实现直接复用；正式实现按 Phase 1+ 的测试与架构要求重写或加固。
- 本报告所有 pending 项必须在 `docs/spikes/phase0-flutter-oh.md` 第 6 节数据表补齐后，才能把本 ADR 更新为最终结论。

## 真机验收计划（验证方式）

按 `docs/spikes/phase0-flutter-oh.md` 第 4–6、8 节执行：

1. 设备要求：至少一台 Android 中端机（与目标客群同档）与一台 HarmonyOS NEXT 真机；记录设备型号、系统版本、Flutter / Flutter-OH 版本。
2. 每台设备完成：冷启动、FPS、内存峰值、扫码成功率与延迟（≥100 次扫码）、单事件写入延迟、1000 条双机同步、包体测量、2 小时连续操作（覆盖扫码/写入/同步混合路径）。
3. 证据归档：`docs/spikes/artifacts/<device-slug>/` 下保存 `metrics.json`、`logcat.txt`/`hilog.txt`、截图与 `notes.md`。
4. 将实测值填入 `docs/spikes/phase0-flutter-oh.md` 第 6 节数据表，并把本 ADR 状态更新为 Accepted（Go）或 Superseded（No-Go）。
5. 报告结论需评审通过后方可作为 Phase 0 关闭依据。

## 若 No-Go：备选方案与迁移路径

按 ADR-0001 的备选顺序评估：

1. **KMP + Compose Multiplatform（首选备选）**：把 `ledger_core` 的事件模型、HLC、投影、同步协议迁移为 Kotlin common module；SQLite 改用 SQLDelight；Flutter UI 改为 Compose Multiplatform；鸿蒙扫码改用 Scan Kit 桥接。事件 schema 与同步协议保持不变，迁移边界清晰；鸿蒙端插件生态较薄，SQLite/相机/打印需重新验证。
2. **KMP + Kuikly（次选）**：若 CMP 的鸿蒙渲染或插件不达标，改用 Kuikly UI；Kotlin 核心模块可复用；注意 Kuikly 不支持 Windows，Windows 端需另选（如 Compose Desktop）；SQLite/相机/打印依赖社区库。
3. **迁移原则**：先冻结 `docs/spikes/phase0-flutter-oh.md` 中的事件 schema 与同步协议（与实现语言无关），再按目标栈重写；现有纯 Dart 实现可作为行为基准与测试向量来源。

## 参考

- `docs/spikes/phase0-flutter-oh.md` — Phase 0 spike 说明、测量口径与实测数据表
- `docs/decisions/ADR-0001-tech-stack-and-license.md` — 技术栈选择与性能/包体门槛
- `plans/offline-pos/requirements.md` — 性能与包体目标
- `plans/offline-pos/implementation-plan.md` — Phase 0 定义与 Rollout
