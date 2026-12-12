---
plan_slug: offline-pos
phase: 0
spike: flutter-oh
status: implemented-pending-device-run
created_at: 2026-12-12
updated_at: 2026-12-12
---

# Phase 0 鸿蒙真机最小切片：扫码 + SQLite + 局域网

## 1. 目的与范围

本切片用于验证 **Flutter + Flutter-OH 能否支撑旺铺通第一版的核心技术路径**，是 Phase 0 的 go/no-go 门禁输入：

- 相机扫码 EAN-13 / QR；
- 扫码结果作为只增事件写入 SQLite；
- 两台设备通过局域网交换事件（1000 条基准）；
- 采集启动、帧率、内存、包体、扫码延迟、写入延迟、同步耗时。

不在本切片范围：

- mDNS/Zeroconf 自动发现（当前用手输 IP；正式版再补）；
- 事件投影、权限、UI 完整度；
- iOS / Windows 平台。

## 2. 代码结构

| 路径 | 说明 |
|---|---|
| `apps/pos_app/lib/spike/main.dart` | Spike 独立入口（`flutter run -t lib/spike/main.dart`） |
| `apps/pos_app/lib/spike/src/pages/scan_page.dart` | Android `mobile_scanner` 相机扫码；鸿蒙 Scan Kit 通道；手动输入兜底 |
| `apps/pos_app/lib/spike/src/pages/events_page.dart` | 事件列表与 1000 条基准事件生成 |
| `apps/pos_app/lib/spike/src/pages/sync_page.dart` | 双机同步（服务端 / 客户端） |
| `apps/pos_app/lib/spike/src/pages/metrics_page.dart` | 指标展示、JSON 导出、2 小时浸泡压测 |
| `apps/pos_app/lib/spike/src/metrics/metrics_service.dart` | 首帧、FPS、内存、扫码/写入延迟采集 |
| `packages/ledger_sqlite/lib/src/event_store.dart` | 只增事件表（`event_id` 主键、`UNIQUE(device_id, seq)`、HLC 索引） |
| `packages/ledger_sqlite/lib/src/sync/` | WebSocket Hello/向量/分批/Ack 同步协议 |
| `packages/ledger_sqlite/test/` | 事件存储与 1000 条双机同步的自动化测试 |

## 3. 构建与运行

### 3.1 通用前置

```bash
# 纯 Dart 包（无需 Flutter SDK）
cd packages/ledger_sqlite
dart pub get
dart test

# Flutter 应用（env-bootstrap 的 fvm/工作区就绪后）
cd apps/pos_app
fvm flutter pub get
```

### 3.2 Android

```bash
cd apps/pos_app
fvm flutter run -t lib/spike/main.dart -d <android-device-id> --release
# 包体测量
fvm flutter build apk --release --split-per-abi
ls -lh build/app/outputs/flutter-apk/
```

注意：Release AndroidManifest 需要 `android.permission.INTERNET`（局域网同步）。Debug 构建默认已包含，Release 构建前确认：

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

### 3.3 HarmonyOS NEXT（Flutter-OH）

1. 安装 CPF-Flutter / Flutter-OH SDK，版本与 ADR-0001 评估的 `3.41.9-ohos` 对齐并在 `.fvmrc` 固定；
2. 生成/接入 `ohos/` 工程目录后，确认 `ohos/entry/src/main/module.json5` 声明网络权限：

```json
"requestPermissions": [
  { "name": "ohos.permission.INTERNET" }
]
```

3. **SQLite**：`sqlite3_flutter_libs` 不支持鸿蒙，`ledger_sqlite` 在检测到 `Platform.operatingSystem == 'ohos'` 时通过 `open.overrideForAll` 加载 `libsqlite3.so`。需将交叉编译的 `libsqlite3.so`（arm64-v8a）放入 HAP：

```bash
# 示例：从 OpenHarmony 系统镜像或自行交叉编译后放入
cp libsqlite3.so apps/pos_app/ohos/entry/libs/arm64-v8a/
```

若目标设备已有系统 SQLite 且路径不同，可在 `main.dart` 调用
`openLedgerDatabase(path, dynamicLibraryPath: '/system/lib64/libsqlite3.so')` 覆盖。

4. **扫码**：`mobile_scanner` 无鸿蒙实现，采用 MethodChannel `wangputong/spike/scanner` 对接系统 `@kit.ScanKit`。ArkTS 侧参考实现（按目标 Flutter-OH 版本的插件 API 调整）：

```ets
// ohos/entry/src/main/ets/plugins/SpikeScanPlugin.ets
import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export default class SpikeScanPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  getUniqueClassName(): string {
    return 'SpikeScanPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'wangputong/spike/scanner');
    this.channel.setMethodCallHandler(this);
    this.context = binding.getApplicationContext() as common.UIAbilityContext;
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'scanBarcode') {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.ALL],
        enableMultiMode: true,
        enableAlbum: false,
      };
      scanBarcode.startScanForResult(this.context, options)
        .then((value: scanBarcode.ScanResult) => result.success(value.originalValue))
        .catch((error: BusinessError) => result.error('SCAN_FAILED', error.message, error));
    } else {
      result.notImplemented();
    }
  }
}
```

并在 EntryAbility 中注册该插件（具体注册方式随 Flutter-OH 版本不同，参考其 `FlutterPlugin` 文档）。若注册失败，App 会提示"鸿蒙扫码插件未注册"，但手动输入路径仍可完成 SQLite 与同步验证，便于把问题定位到扫码单项。

5. 构建：

```bash
cd apps/pos_app
fvm flutter build hap --release
ls -lh build/ohos/hap/
```

## 4. 测量口径

| 指标 | 口径 | 采集方式 |
|---|---|---|
| 冷启动 | 进程启动（`main()` 入口）到首帧回调 | `MetricsService.processStart` + `addPostFrameCallback` |
| FPS | 指标页动画探针持续运行时的帧间隔均值 | `SchedulerBinding.addTimingsCallback` |
| 内存峰值 | `ProcessInfo.currentRss` 每 2 秒采样，取峰值 | `MetricsService` |
| 扫码识别延迟（Android 相机） | 摄像头预览就绪（`MobileScannerController.isRunning == true`）→ `onDetect` 回调，仅统计相机识别事件；无原生识别打点时该值为上界（含取景时间），不得与系统扫码耗时混合 | `ScanLatencyTracker` + `ScanPage` 记录 |
| 系统扫码耗时（HarmonyOS） | `scanWithOhosScanKit()` 调用前后 `Stopwatch`，包含系统扫码 UI 停留与人工操作，仅作参考，不参与扫码识别延迟统计 | `ScanPage._invokeOhosScan` 记录 |
| 手动输入 | 不进入任何扫码延迟统计 | `ScanPage` 手动输入路径 |
| 写入延迟 | 单事件 `INSERT` 前后 `Stopwatch` | `SqliteEventStore.append` |
| 1000 条同步 | 客户端连接开始到 Ack 完成 | `SyncResult.duration` |
| 包体 | APK / HAP 文件大小 | 构建产物 |
| 2 小时稳定性 | 浸泡模式每 500ms 写入一条，观察崩溃/ANR/内存 | 指标页浸泡按钮 + `adb logcat` / `hdc hilog` |

导出 JSON：指标页 →「导出指标 JSON」，文件位于应用支持目录；同时保留 `adb logcat` / `hdc hilog` 与截图，归档到 `docs/spikes/artifacts/<设备型号>/`。

## 5. 双机同步步骤

1. 设备 A（接收端）：同步页 →「启动服务」，记录显示的 `IP:8765`；
2. 设备 A：事件页 →「生成 1000 条基准事件」；
3. 设备 B（发起端）：同步页输入 A 的 IP →「开始双向同步」；
4. 记录 B 页面显示的「接收 1000 条…用时 xx ms」，并核对两端事件总数一致（A 1000 / B 1000）；
5. 重复一次同步，确认幂等（接收 0、发送 0、总数不变）。

自动化基线（macOS 本机、回环网络、非真机）：`cd packages/ledger_sqlite && dart test` 中 1000 条事件同步约 0.4–0.9 秒（约 1100–2500 events/s，视机器负载），仅用于证明协议实现正确，不作为真机指标。

## 6. 实测数据表

> 状态：**待真机执行后填写**。当前仓库完成代码与测量工具，无法在无真机的 CI/开发容器中产生有效设备数据。

| 指标 | 门槛（ADR-0001） | Android 实测 | HarmonyOS NEXT 实测 |
|---|---|---|---|
| 设备型号 / 系统版本 / Flutter(-OH) 版本 | — | 待填 | 待填 |
| 冷启动（进程→首帧） | ≤ 2000 ms | 待填 | 待填 |
| FPS（动画探针） | ≥ 58 fps | 待填 | 待填 |
| 内存峰值 | ≤ 200 MB | 待填 | 待填 |
| 扫码成功率 | ≥ 98% | 待填 | 待填 |
| 扫码中位延迟 | ≤ 300 ms | 待填 | 待填 |
| 单事件 SQLite 写入 | ≤ 50 ms | 待填 | 待填 |
| 双机 1000 条同步 | ≤ 5000 ms | 待填 | 待填 |
| APK（arm64）/ HAP 包体 | ≤ 40 MB / ≤ 50 MB | 待填 | 待填 |
| 2 小时连续操作 | 无崩溃/ANR | 待填 | 待填 |

## 7. 已知风险与未决问题

- `mobile_scanner` 无官方鸿蒙插件，扫码依赖 Scan Kit 桥接；若 Flutter-OH 的 MethodChannel/插件注册机制与示例不一致，需要按实际 SDK 调整。
- `sqlite3_flutter_libs` 不支持鸿蒙，HAP 需自带 `libsqlite3.so`；ABI 与系统库版本需真机确认。本切片固定 `sqlite3 2.9.x + sqlite3_flutter_libs 0.5.x` 的 FFI 路线（3.x 的 native assets 构建暂无鸿蒙目标）。
- 局域网发现本切片仅支持手输 IP，mDNS 留待 Phase 3；Android 9+ 的明文 HTTP/WS 限制对本机 WebSocket 无影响，但正式版仍需网络策略评估。
- 2 小时浸泡为应用内自动写入，不能替代人工操作路径；真机验收仍需按验收标准执行一次完整人工流程。
- 本机已安装 Flutter 3.50.3 / Dart 3.14.3，已执行 `flutter analyze` 与 `flutter test`；本环境无 Android SDK 与真机，无法完成 Android 构建/真机运行，真机验证由具备设备的执行者完成。

## 8. 真机执行记录归档

建议每台设备建立 `docs/spikes/artifacts/<device-slug>/`：

- `metrics.json`（App 导出）；
- `logcat.txt` / `hilog.txt`；
- `screenshots/`（扫码页、事件页、同步页、指标页）；
- `notes.md`（设备型号、系统版本、Flutter-OH 版本、异常与时间点）。

完成后将数据填入第 6 节并更新 `docs/decisions/ADR-0004-phase0-spike-result.md`（由 spike-report 任务产出）。
