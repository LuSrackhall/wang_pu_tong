---
plan_slug: offline-pos
phase: implementation-plan
rig: wang_pu_tong
rig_root: /Volumes/SSD980/dsh-safe/wang_pu_tong
artifact_root: /Volumes/SSD980/dsh-safe/wang_pu_tong/plans
requirements_file: /Volumes/SSD980/dsh-safe/wang_pu_tong/plans/offline-pos/requirements.md
status: approved
created_at: 2026-12-12T07:05:00Z
updated_at: 2026-12-14T02:00:00Z
---

# Implementation Plan: 旺铺通（离线优先收银系统）第一版

## Summary

- 技术路线：**Flutter + Dart**。核心逻辑做成**纯 Dart 包**（事件账本、投影、同步协议、HLC、确定性模拟器），Flutter 只承担 UI 与平台适配层。
- 第一版范围：**单机档 + 同店多机档 + 店主机档**；Android + HarmonyOS NEXT 首发，Windows 后续，iOS/macOS 后续可选。
- 数据模型：**一切皆事件 + 投影可重放**；库存/余额不存可变字段；事件全局唯一 ID、导入幂等。
- 同步：事件触发为主、定时兜底；局域网 P2P / 店主机；不做实时。
- 许可证：Apache-2.0。仓库：https://github.com/LuSrackhall/wang_pu_tong （无 README）。
- 发布模型：**edge 持续部署 + stable 持续交付**（主干开发、自动出 edge 包、stable 审批后提升同一产物）。
- 验证方式：**GitHub Actions 为第一验证环境**（公开仓库标准 runner 免费）；整体采用**风险驱动的分层测试策略**（核心逻辑测试先行，不强制全项目 TDD），本地只做编辑与轻量检查。

## Current System

- 仓库 `wang_pu_tong`：空项目，仅初始提交 `acd487b`，无任何代码。
- GitHub 公开仓库已创建：`LuSrackhall/wang_pu_tong`，无 README。
- 本机环境：macOS 27.2.1；已安装 Node、Rust、Python；**未安装 Flutter/Dart**；**未安装完整 Xcode**（仅 Command Line Tools）。开发前需安装 Flutter SDK（建议用 fvm 固定版本）。
- 本地资源有限：重构建、模拟器、多平台打包全部交给 GitHub Actions；本地仅做编辑和轻量 `dart test`。
- 无现有应用、无数据库、无 CI。

## Proposed Implementation

### 1. 仓库结构

```text
wang_pu_tong/
├── apps/
│   └── pos_app/                 # Flutter 应用：Android/iOS/Windows/macOS/鸿蒙
├── packages/
│   ├── ledger_core/             # 纯 Dart：事件模型、投影、同步协议、HLC、模拟器
│   └── ledger_sqlite/           # SQLite 事件存储与查询（纯 Dart + FFI）
├── tools/
│   └── simulator/               # 确定性模拟器 CLI（可独立运行于 CI）
├── docs/                        # 架构说明、ADR、硬件适配说明
├── plans/
│   └── offline-pos/             # requirements.md / implementation-plan.md / tasks.md
└── .github/
    └── workflows/
        ├── ci.yml
        ├── edge.yml
        ├── release.yml
        ├── build-apple.yml
        └── sim-nightly.yml
```

使用 Dart pub workspace 管理 monorepo；`ledger_core` 与 `ledger_sqlite` 不得 import Flutter。

### 2. 事件账本

#### 2.1 事件通用字段

所有事件只增不改，字段至少包含：

| 字段 | 说明 |
|---|---|
| `event_id` | UUIDv7（全局唯一，含时间前缀） |
| `store_id` | 店铺 ID |
| `device_id` | 产生事件的设备 ID |
| `seq` | 每设备单调递增序号（用于缺口检测） |
| `type` | 事件类型，如 `sale.committed` |
| `schema_version` | 事件 schema 版本 |
| `hlc` | 混合逻辑时钟：物理毫秒 + 逻辑计数 + device_id 决胜 |
| `occurred_at` | 设备本地时间（仅展示/审计用，不用于合并排序） |
| `payload` | JSON 事件体 |
| `received_at` | 本地入库时间 |

约束：

- `PRIMARY KEY(event_id)`；`UNIQUE(device_id, seq)`；按 `hlc` 建索引。
- 任何业务修正（退货、冲正、改价）都产生新事件，绝不 update/delete 历史事件。
- 事件 `payload` 的 schema 一旦发布必须向后兼容；新增字段允许，删除/改义禁止。

#### 2.2 第一版事件类型

| 事件 | 关键 payload |
|---|---|
| `sale.committed` | `sale_id`, `lines[{product_id, sku, name, qty, unit_price, discount}]`, `payments[{method, amount}]`, `total`, `operator_id`, `shift_id` |
| `sale.voided` | `sale_id`, `reason`, `operator_id` |
| `return.committed` | `return_id`, `original_sale_id`, `lines`, `refund_method`, `operator_id` |
| `stock.moved` | `movement_id`, `product_id`, `direction`(in/out/adjust), `qty`, `reason`, `reference` |
| `product.created` | `product_id`, `sku`, `name`, `category`, `unit`, `initial_price` |
| `product.updated` | `product_id`, `changed_fields`, `old_values` |
| `price.changed` | `product_id`, `old_price`, `new_price`, `effective_at`, `operator_id` |
| `shift.opened` | `shift_id`, `operator_id`, `opening_cash` |
| `shift.closed` | `shift_id`, `closing_cash`, `expected_cash`, `variance` |
| `store.settings_updated` | `key`, `value`, `operator_id` |

#### 2.3 投影

- 库存 = 初始库存 + Σ(入库 − 出库)；不存 `inventory.qty` 可变字段。
- 销售汇总 = Σ(收银 − 退货 − 冲正)。
- 投影表可随时从事件重建；保留 `projection_meta`（已应用的最大 `hlc` / 事件位置）。
- 快照：按 `hlc` 水位生成快照，快照只用于加速恢复，事件账本永远是权威。

### 3. 同步协议

#### 3.1 版本向量与水位

- 每台设备维护 `vector: Map<device_id, max_seq>`，表示「已见过该设备的哪些事件」。
- 每台设备维护 `hlc_watermark`（本地已见最大 HLC）。
- 同步握手交换 `Hello {store_id, device_id, protocol_version, vector, hlc_watermark}`。

#### 3.2 同步流程

1. 双方交换 `Hello`，计算各自缺少的 `(device_id, seq)` 区间。
2. 按 `(device_id, seq)` 批量发送事件（默认 500 条/批），接收方逐条校验：
   - `event_id` 是否重复 → 幂等跳过；
   - `store_id` 是否匹配；
   - `schema_version` 是否支持；
   - `seq` 是否连续（缺口记录，等待补拉）。
3. 接收方写入事件，更新 vector；返回 `Ack {vector, accepted_count, duplicate_count}`。
4. 双方重复直到无新事件；同步完成记录 `last_success_at`。

#### 3.3 快照与历史回拉

- 新设备或落后超过阈值（例如 30 天 / 10 万条事件）时，对方发送**快照 + 快照水位之后的事件**。
- 快照包含：投影表、vector、hlc_watermark、schema_version、内容哈希（BLAKE3/SHA-256）。
- 快照只作为加速手段，校验失败可退回全量事件回放。

#### 3.4 冲突边界

- 收银单/退货单/出入库：只增事件，合并=并集，无冲突。
- 商品资料/价格：字段级 LWW（按 HLC，高者胜；HLC 相同按 device_id 字典序），保留全部历史事件供审计。
- 库存/余额：永远由投影计算，不合并数值。
- 唯一性冲突（同一手机号/条码重复）：列出冲突，人工去重，不自动合并。

#### 3.5 传输与配对

- 局域网：mDNS/Zeroconf 发现 + WebSocket（或 QUIC）连接；配对二维码包含 `store_id`、`device_id`、设备公钥。
- 首次配对需双方确认；后续自动发现；允许手动输入 IP 兜底。
- 云端中继不在第一版；`sync_peer` 角色预留 `cloud_relay` 配置。

### 4. 拓扑配置

同一 App 通过 `StoreConfig` 支持：

- `standalone`：单机档，仅本地库 + 导出导入。
- `peer`：同店多机档，设备两两同步。
- `hub`：店主机档，`role = store_host` 的设备作为同步中枢；终端只与店主机同步，店主机可持有全量账本。
- `cloud_relay`：预留（第一版不实现）。

「一雇人，就建议上主机」作为产品内提示，不作为强制。

### 5. 离线/在线状态模型

- 不做全局 `isOnline`；每条链路独立维护 `last_success_at`、`last_attempt_at`、`consecutive_failures`、`last_error`、`peer_vector`。
- 链路状态：`connected` / `fresh` / `stale` / `unreachable` / `unknown`。
- UI 展示：每台对端最后同步时间与数据新鲜度；本机永远显示「可用」。
- 储值/会员第一版不做；后续如做，必须要求权威节点实时授权，不依赖终端在线判断。

### 6. Flutter 应用架构

- 状态管理：Riverpod；路由：go_router；UI：Material 3，按 POS 大按钮/高对比度设计。
- `ledger_core`：纯 Dart，无 Flutter import；可在 `dart test` 与模拟器 CLI 中运行。
- `ledger_sqlite`：基于 `sqlite3` FFI 的轻量 DAO；Android/iOS/Windows/macOS 使用系统或打包 SQLite；鸿蒙通过 `libsqlite3.so` + NAPI/FFI 适配（spike 验证）。
- 平台适配层（`apps/pos_app/lib/platform/`）：
  - `BarcodeScanner` 接口：Android CameraX + ML Kit/ZXing；鸿蒙 CameraKit/Scan Kit 或 ZXing-C++；Windows USB HID 键盘楔入；iOS AVFoundation（后续）。
  - `ReceiptPrinter` 接口（后续）：ESC/POS over USB/网络/蓝牙；Windows 走 Win32 打印 API。
  - `DeviceInfo`、`Paths`、`Permissions` 等 expect/actual 封装。
- 同步服务：`SyncService` 管理 peer 发现、连接、重试、状态；与 UI 解耦，可在纯 Dart 测试中模拟。

### 7. CI / 发布（按确认的策略）

#### 7.1 日常 CI

`ci.yml`（push/PR，Ubuntu + Windows）：

- Ubuntu：`dart format --set-exit-if-changed`、`flutter analyze`、`dart test packages/ledger_core`、模拟器短跑、`flutter build apk --release --split-per-abi`。
- Ubuntu（可选）：`reactivecircus/android-emulator-runner` 启动 Android 模拟器，跑 `flutter test integration_test` 冒烟。
- Windows：`flutter build windows --release`。
- 两个 job 是主门禁；通过才算主路线 OK。

#### 7.2 Apple 异步构建

`build-apple.yml`：

- 独立 workflow；`workflow_run` 监听 `ci.yml` 成功（或 `workflow_dispatch` / tag）。
- `macos-latest`：`flutter build ios --no-codesign`、`flutter build macos`。
- 非 required check，不阻塞日常 PR；失败在 Actions 中可见。
- 第一版 iOS/macOS 不在交付范围，workflow 可先不启用。

#### 7.3 鸿蒙构建

- 标准 GitHub runner 无 DevEco/ohpm/hvigor 环境。
- 先在本地 Mac 上手动构建 HAP；后续尝试在 `macos-latest`/`windows-latest` 安装 Flutter-OH + OpenHarmony SDK 命令行工具，或使用自托管 runner。
- `build-harmony.yml` 独立、非阻塞，不放进日常门禁。

#### 7.4 edge / stable 发布

- `edge.yml`：push `main` → 构建 Android APK/AAB、Windows 安装包 → 发布 GitHub Pre-release `edge-<sha>`（自动）。
- `release.yml`：tag `v*` → 把 edge 已测试产物提升为 stable Release（不重编，校验哈希）→ 上传安装包、校验和、自动 changelog。
- 版本号：Conventional Commits + `release-please`；`pubspec.yaml` 的 `version` 由 release PR 更新；构建号用 GitHub run number。
- 渠道：`edge` → `beta` → `stable`；stable 需 GitHub Environment 人工审批。
- Android/鸿蒙商店分阶段放量；Windows 自动更新分波；保留上一版安装包用于回滚。

### 8. 关键模块与接口

```dart
// packages/ledger_core/lib/src/event.dart
abstract class DomainEvent {
  String get eventId;
  String get storeId;
  String get deviceId;
  int get seq;
  String get type;
  int get schemaVersion;
  Hlc get hlc;
  Map<String, Object?> get payload;
}

// packages/ledger_core/lib/src/event_store.dart
abstract interface class EventStore {
  Future<void> append(DomainEvent event);
  Future<List<DomainEvent>> eventsAfter(VersionVector vector, {int limit});
  Future<VersionVector> currentVector();
  Future<void> applySnapshot(Snapshot snapshot);
}

// packages/ledger_core/lib/src/sync/sync_peer.dart
abstract interface class SyncTransport {
  Future<void> connect(PeerAddress address);
  Future<Hello> exchangeHello(Hello hello);
  Future<SyncBatch> sendBatch(SyncBatch batch);
}
```

具体实现按上述接口拆分，便于纯 Dart 模拟器替换传输层与存储层。

### 9. 反馈渠道（Phase 6）

- 新增 `apps/pos_app/lib/features/feedback/`：
  - `domain/feedback_models.dart`：`FeedbackKind`（问题/建议/使用咨询/其他）、`FeedbackAttachment`、`FeedbackDraft`、`FeedbackDiagnostics`（白名单字段，`toJson`）、`FeedbackPackage.toMarkdown()`。
  - `data/feedback_diagnostics_collector.dart`：从 Riverpod providers 采集诊断信息并生成反馈包；任一子系统不可用时降级为「未知」，不阻塞反馈页打开。
  - `data/feedback_export_service.dart`：`FeedbackExportService` 接口 + 生产实现（`SharePlus.instance.share`、`file_selector`/`path_provider` 保存 ZIP；图片选择与附件分享）。
  - `feedback_page.dart`：类型选择、描述（必填）、联系方式（可选）、图片附件（最多 3 张，预览/删除）、诊断信息开关与预览、发送/导出反馈包按钮。
- Phase 6.1 打磨：主操作改为「发送反馈」，「保存 Markdown」改为「导出反馈包」；完整反馈包预览包含日志与附件清单；设备型号采集改为异步，避免设置页首开阻塞。
- 诊断字段：应用版本、`GC_BUILD_COMMIT`/`GC_BUILD_TIMESTAMP`（`String.fromEnvironment`）、平台与系统版本、处理器数、设备型号（平台可获取时）、store_id/device_id 的 SHA-256 前 12 位、`StoreTopology`/`StoreRole`、配对设备数、最近成功同步时间、失败/缺口计数、事件总数、最后事件时间、`AppLogger` 最近 100 条（堆栈截断 4KB）。
- 隐私：诊断 DTO 只含白名单字段，不读取销售、商品、顾客数据；store_id/device_id 哈希截断；单元测试断言输出中不出现金额、商品名、密钥与完整 ID。
- 设置入口：`settings_page.dart` 增加「意见反馈」卡片（key `settings-feedback`），`router.dart` 增加 `/settings/feedback` 路由。
- 工程侧：`.github/ISSUE_TEMPLATE/user_feedback.yml`（Issue Form，标签 `source:user-feedback｜用户反馈来源`、`needs-triage｜待分诊`）、`docs/feedback.md`（流程与隐私说明）、`docs/feedback/triage-rubric.md`（供 `github-issue-triage --var triage_rubric_path=...`）、`docs/decisions/ADR-0006-feedback-channel.md`（无服务端、本地导出、人工转 issue 的决策记录）。
- 构建元数据：`edge.yml` 的 Android 构建、`build-apple.yml`、`build-harmony.yml` 补 `--dart-define=GC_APP_VERSION/GC_BUILD_COMMIT/GC_BUILD_TIMESTAMP`；`build-windows.yml` 已有，校验不回归。
- 测试：单元测试覆盖诊断采集、脱敏与 Markdown 渲染；widget 测试覆盖反馈页表单、诊断开关与设置入口。

### 10. 反馈闭环（Phase 7）

- `domain/feedback_models.dart`：
  - 新增 `generateFeedbackId({DateTime? now, Random? random})`，格式 `WPT-FB-YYYYMMDD-XXXXXX`（Crockford Base32 六位随机码，默认 `Random.secure`；测试可注入种子）。
  - `FeedbackPackage` 增加 `feedbackId`、`createdAt`；`toMarkdown()` 输出 YAML frontmatter（`feedback_id`/`feedback_kind`/`created_at`/`app_version`/`platform`）并在「反馈内容」章节显示反馈编号；新增 `toIssueMarkdown()` 供公开 Issue 使用，自动去除联系方式。
- `domain/feedback_status.dart`：`FeedbackIssueState`（`notFound`/`accepted`/`inProgress`/`fixed`/`closed`/`unknown`）与 `FeedbackIssueStatus`（issueNumber、htmlUrl、title、labels、updatedAt）。
- `data/feedback_history_store.dart`：`FeedbackHistoryEntry`（编号、类型、描述、联系方式、创建时间、Issue 编号/URL、状态快照、最后检查时间）+ `FeedbackHistoryStore` 接口 + `FileFeedbackHistoryStore`（应用支持目录 `feedback/history.json`，最多 100 条，按编号 upsert，文件损坏回退空表）。
- `data/feedback_status_source.dart`：`FeedbackStatusSource` 接口 + `GitHubFeedbackStatusSource`；调用 `GET https://api.github.com/search/issues?q=<编号>+repo:LuSrackhall/wang_pu_tong&per_page=5`，`HttpClient` 可注入、8 秒超时；优先按 `status:accepted｜已受理`/`status:in-progress｜处理中`/`status:fixed｜已修复`/`status:wontfix｜不处理` 标签映射，无标签时按 Issue state 映射（open=已受理，closed completed=已处理，closed not_planned=已关闭）。
- `feedback_page.dart`：进入页面生成一次反馈编号并在表单顶部展示；发送或导出任一路径成功后 upsert 本地历史；提示用户可在「我的反馈」查询进度。
- `feedback_history_page.dart` + 路由 `/settings/feedback/history`：倒序列出记录（编号、类型、摘要、状态 chip、Issue 编号、更新时间）；支持单条刷新与全部刷新；空态说明；离线/API 失败展示缓存状态与错误提示。
- `settings_page.dart`：意见反馈入口副标题补充「可在应用内查看处理进度」。
- 工程侧：`.github/ISSUE_TEMPLATE/user_feedback.yml` 增加 `feedback-id` 输入、删除 `contact` 输入并在说明中声明联系方式不得写入公开 Issue；`tools/feedback/file_issue.sh` 支持 `--dry-run`、`--repo` 覆盖，解析 frontmatter、去除联系方式、标题 `[反馈] <编号> <摘要>`；`tools/feedback/test_file_issue.sh` 用固定夹具断言标题、标签与脱敏结果。
- 文档：`docs/feedback.md` 增加「反馈闭环」「我的反馈」「状态含义」章节；`docs/decisions/ADR-0007-feedback-loop.md` 记录本地历史 + 公开 GitHub Issue 状态源、无服务端与隐私边界。
- CI：`tools/ci/check-feedback-template.sh` 增加 feedback-id 字段存在与 contact 字段禁入断言；CI Ubuntu job 增加 `bash tools/feedback/test_file_issue.sh`。
- 测试：反馈编号格式/唯一性、Markdown frontmatter 与公开版脱敏、历史存储 roundtrip/损坏回退/上限、GitHub 状态解析（not found/open/closed/labels）、页面记录与状态刷新、脚本 dry-run。

### 11. 反馈中继与在线提交（Phase 8）

- `services/feedback_relay/`：
  - `wrangler.toml`：Worker 名称 `wangputong-feedback-relay`、`main = "src/index.js"`、`compatibility_date = "2026-12-13"`、`GITHUB_REPO = "LuSrackhall/wang_pu_tong"`；仅使用 Workers 免费计划（无 R2/D1/Queues/Durable Objects）。
  - `src/index.js`：`POST /v1/feedback` 接收 JSON（`feedback_id`/`kind`/`created_at`/`description`/`body`/`app_version`/`platform`）；校验反馈编号 `WPT-FB-YYYYMMDD-XXXXXX`、类型白名单、描述非空、正文 ≤ 60KB；校验通过后调用 GitHub `POST /repos/<repo>/issues`（服务端 Secret `GITHUB_TOKEN`），标题 `[反馈] <编号> <摘要>`、标签 `source:user-feedback｜用户反馈来源`/`needs-triage｜待分诊`，正文使用 App 生成的公开版 Markdown；返回 `{ok, issue_number, issue_url}`。`GET /health` 返回 `{ok:true}`。不记录请求正文与联系方式；无 CORS 需求（原生 App）。
  - `test/worker.test.js`：Node `node:test` 覆盖请求校验、标题摘要、GitHub 请求体、错误映射与健康检查（注入 mock fetch）。
  - `package.json`：仅 devDependency `wrangler`；`npm test` 运行 node --test。
- `tools/feedback/deploy_relay.sh`：校验 `CLOUDFLARE_API_TOKEN`/`CLOUDFLARE_ACCOUNT_ID`/`GITHUB_TOKEN`/`FEEDBACK_APP_TOKEN`，在 `services/feedback_relay` 执行 `npx wrangler deploy`，再用 `wrangler secret put` 写入 `GITHUB_TOKEN` 与 `APP_TOKEN`；支持 `--dry-run` 检查。
- `.github/workflows/deploy-feedback-relay.yml`：`workflow_dispatch` + `push`（仅 `services/feedback_relay/**`/部署脚本变更）触发；从 GitHub Secrets 读取 `CLOUDFLARE_API_TOKEN`、`CLOUDFLARE_ACCOUNT_ID`、`FEEDBACK_GITHUB_TOKEN`、`FEEDBACK_APP_TOKEN`，执行 wrangler deploy 与 secrets 写入；不打印 token。
- App 端：
  - `features/feedback/data/feedback_relay_client.dart`：`FeedbackRelayClient` 接口 + `HttpFeedbackRelayClient`；端点/调用令牌来自 `String.fromEnvironment('GC_FEEDBACK_RELAY_URL')` 与 `GC_FEEDBACK_RELAY_TOKEN`；`submit(FeedbackPackage)` 发送公开版 Markdown 与元数据，超时 30 秒（含图片上传），解析 `issue_number`/`issue_url`；未配置视为不可用。
  - `features/feedback/application/feedback_relay_providers.dart`：`feedbackRelayClientProvider`、`feedbackRelayAvailableProvider`；测试可注入 fake。
  - `feedback_page.dart`：中继可用时显示主操作「在线提交」，提交成功后把 Issue 编号/URL 与状态 `accepted` 写入本地历史并提示；失败/未配置时保留「发送反馈」「导出反馈包」手动路径并提示原因；页面说明在线提交不含联系方式。
  - `feedback_history_page.dart`：对已有 Issue 的记录展示 Issue 编号与最后状态；无需额外网络依赖。
- 构建注入：`edge.yml` Android、`build-windows.yml`、`build-apple.yml`、`build-harmony.yml` 增加可选 `GC_FEEDBACK_RELAY_URL`（GitHub 仓库 variable）与 `GC_FEEDBACK_RELAY_TOKEN`（GitHub 仓库 secret），未配置时为空，App 自动隐藏在线提交。
- 文档：`docs/feedback-relay.md`（架构、Cloudflare 注册/Worker 部署、GitHub Secrets/Worker Secrets、成本边界、回滚）、`docs/decisions/ADR-0008-feedback-relay.md`（中继是可选组件、免费计划、token 边界与隐私取舍）。
- 测试：`node --test services/feedback_relay/test/*.test.js`；`fvm flutter test apps/pos_app` 覆盖 relay client 成功/失败/超时与反馈页在线提交路径。

### 12. 反馈图片完整传递（Phase 9）

- App 反馈包：
  - `data/feedback_export_service.dart`：新增 ZIP 反馈包构建（`feedback.md` + `attachments/<序号>-<名称>`，使用 `archive` 纯 Dart 包）；`sharePackage` 生成临时 ZIP 并作为单一文件分享，`text` 同时附带短说明；`savePackage` 保存 ZIP（桌面端 `getSaveLocation`）。
  - `feedback_page.dart`：完整反馈包预览区显示 `_attachments` 的实际缩略图（`Image.file` + 文件名），Markdown 预览仍含附件清单；移除复制按钮，完整图文统一走发送反馈/导出反馈包；发送/导出提示改为 ZIP 包包含 N 张图片。
  - `pubspec.yaml`：增加 `archive` 依赖（纯 Dart，覆盖四端）。
- 在线图片：
  - `data/feedback_relay_client.dart`：`buildPayload` 读取图片文件并加入 `images: [{name, mime_type, data_base64}]`（最多 3 张，单张/总大小限制与错误提示）。
  - `services/feedback_relay/src/index.js`：接收 `images`；创建/复用 GitHub Release tag `feedback-assets`，通过 `uploads.github.com` 上传资产；Issue 正文写入 `![图片N](资产URL)` 与附件清单；上传失败返回 `image_upload_failed`，不返回成功。
  - `services/feedback_relay/test/worker.test.js`：覆盖无图、带图上传顺序、Release 复用/创建、上传失败、Issue 正文链接。
  - `docs/feedback-relay.md` / `docs/decisions/ADR-0009-feedback-images.md`：记录 Release 附件公开存储、PAT 需 `Contents: Read and write`、隐私与清理策略。
- 文档与测试：`fvm flutter test apps/pos_app` 覆盖 ZIP 分享/保存、预览缩略图与 relay images payload；`node --test services/feedback_relay/test/*.test.js`；`actionlint`。

## Testing

- **开发方式：风险驱动的分层测试（不强制全项目 TDD）**。核心域模型（事件 schema、HLC、投影、金额/库存）采用 spec-first + 测试先行；UI/交互用 widget/验收/探索式测试；平台/硬件用 spike + 设备冒烟；分布式同步以确定性模拟为主。PR 不通过 CI 不合并。
- **CI 优先**：所有可自动化的验证跑 GitHub Actions（公开仓库标准 runner 免费）；本地只做编辑和轻量 `dart test`，不承担重构建/模拟器/设备验证。
- **单元测试**：事件序列化/反序列化、HLC 排序、投影计算、金额计算。
- **属性测试**：事件并集满足交换律/结合律/幂等；任意顺序重放投影一致；重复导入不改变账目。
- **确定性模拟器**：种子化虚拟设备、虚拟时钟、网络（延迟/丢包/乱序/重复/分区）、崩溃恢复、手工导出导入；每次运行生成可复现报告（seed、操作日志、设备事件集差异）。
- **黄金账目测试**：构造一天营业数据，手工计算总额/库存，与投影结果逐项比对。
- **导入幂等测试**：同一批次导入两次、重叠批次、断点续传。
- **设备集成测试**：Android 模拟器/真机；鸿蒙真机（相机扫码 + SQLite + 局域网）；Windows 构建与硬件冒烟。
- **覆盖率门槛**：`packages/ledger_core` 行覆盖率 ≥85%，核心同步/投影模块分支覆盖率 ≥75%；报告作为 CI artifact。
- **CI 门禁**：PR 跑短模拟；`sim-nightly.yml` 跑长随机模拟并保留失败种子。
- **性能门槛**（鸿蒙 spike 与后续回归）：冷启动 ≤2s、列表 ≥58fps、内存峰值 ≤200MB、扫码中位 ≤300ms、单事件写入 ≤50ms、双机 1000 事件同步 ≤5s。

## Rollout

- **Phase 0（技术验证）**：安装 Flutter SDK；创建项目骨架；在鸿蒙真机完成「扫码 + SQLite + 局域网」最小切片；记录实测数据，决定是否锁定 Flutter。
- **Phase 1（核心账本）**：`ledger_core` 事件模型、SQLite 存储、投影、确定性模拟器、属性测试。
- **Phase 2（单机档）**：商品、收银、退货、库存、日结、导出导入；单机档完整可用。
- **Phase 3（同店多机）**：设备配对、局域网同步、状态 UI、冲突处理；双机/三机验收。
- **Phase 4（店主机档）**：主机角色配置、终端发现、店主机全量账本、换机恢复、数据不依赖员工手机。
- **Phase 5（Windows）**：Flutter Windows 适配、USB 扫码枪/ESC-POS 打印/钱箱、安装包与自动更新。
- **Phase 6（反馈渠道）**：应用内意见反馈、自动诊断包、分享/导出、GitHub Issue 模板与分诊规则；无服务端、不采集账目明细。
- **Phase 7（反馈闭环）**：反馈编号、本地「我的反馈」、GitHub Issue 状态查询、单命令 Issue 建档与公开 Issue 隐私约束；反馈可追溯、可验证。
- **Phase 8（反馈中继）**：Cloudflare Worker 在线提交、服务端 GitHub Issue 建档、App 端失败回退与部署流水线；老板无需账号即可提交。
- **Phase 9（反馈图片）**：ZIP 反馈包、预览缩略图、分享/导出图片完整传递，在线提交通过 GitHub Release 附件携带图片。
- **后续（iOS/macOS）**：Xcode 环境、签名、本地网络权限、蓝牙打印机 MFi 评估；不纳入第一版。

发布节奏：`edge` 随 main 自动出；`beta` 每周；`stable` 按质量门禁审批，分阶段放量；hotfix 从最近 stable tag 修，修复合入 main。

## Open Questions

- Flutter-OH 在目标鸿蒙真机上的相机扫码、SQLite、局域网稳定性（Phase 0 决定）。
- 鸿蒙上 SQLite 库的打包方式与 ABI（`libsqlite3.so` 或系统 RDB）。
- 扫码库选型（ML Kit 是否依赖 GMS；ZXing-C++ 的鸿蒙封装）。
- 同步传输选 WebSocket 还是 QUIC（鸿蒙端库支持情况）。
- 店主机硬件形态（专用小主机 / 旧电脑 / 常驻平板）与最低配置。
- 第一版是否包含小票打印（当前 requirements 列为 Out of Scope，需用户确认优先级）。
- 目标设备最低配置（Android 版本/内存，鸿蒙 API 版本）。
- 商店上架渠道与账号（国内 Android 商店、AppGallery、Windows 签名）。
