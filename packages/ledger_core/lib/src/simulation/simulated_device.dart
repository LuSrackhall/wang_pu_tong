import '../event.dart';
import '../hlc.dart';
import 'simulated_ledger.dart';
import 'virtual_clock.dart';

/// 模拟中的一台虚拟设备：持有内存账本与本地 HLC 状态。
class SimulatedDevice {
  SimulatedDevice({
    required this.deviceId,
    required this.storeId,
    required this.index,
    required this.clock,
  });

  final String deviceId;
  final String storeId;
  final int index;
  final VirtualClock clock;

  final SimulatedLedger ledger = SimulatedLedger();

  bool running = true;
  int importedEventCount = 0;
  int duplicateImportCount = 0;

  Hlc? _hlc;

  Hlc get hlcWatermark =>
      _hlc ??
      Hlc(
        physical: clock.now.millisecondsSinceEpoch,
        logical: 0,
        deviceId: deviceId,
      );

  /// 追加一条本地事件，seq 与 HLC 由设备本地状态决定。
  LedgerEvent appendEvent({
    required String type,
    required Map<String, Object?> payload,
    required String eventId,
  }) {
    final now = clock.now;
    final hlc = Hlc.now(deviceId: deviceId, previous: _hlc, now: now);
    final event = LedgerEvent.create(
      storeId: storeId,
      deviceId: deviceId,
      seq: ledger.maxSeqFor(deviceId) + 1,
      type: type,
      payload: payload,
      hlc: hlc,
      eventId: eventId,
      now: now,
    );
    if (ledger.append(event) != 1) {
      throw StateError('local event append was rejected: ${event.eventId}');
    }
    _hlc = hlc;
    return event;
  }

  /// 导入一批远端事件；重复 `event_id` 会被幂等忽略。
  ///
  /// [accept] 是测试/故障注入钩子：返回 false 的事件被丢弃，用于验证
  /// 失败场景的定位与最小化能力。
  int importEvents(
    Iterable<LedgerEvent> events, {
    bool Function(SimulatedDevice device, LedgerEvent event)? accept,
  }) {
    var inserted = 0;
    for (final event in events) {
      if (accept != null && !accept(this, event)) {
        continue;
      }
      _hlc = Hlc.receive(
        local: hlcWatermark,
        remote: event.hlc,
        deviceId: deviceId,
        now: clock.now,
      );
      final delta = ledger.append(event);
      if (delta == 1) {
        importedEventCount++;
      } else {
        duplicateImportCount++;
      }
      inserted += delta;
    }
    return inserted;
  }

  /// 导出全部事件（手工导出/导入与恢复路径使用）。
  List<Map<String, Object?>> exportEvents() =>
      ledger.allEvents().map((event) => event.toJson()).toList(growable: false);
}

/// 按线路 JSON 解码事件列表。
List<LedgerEvent> decodeEvents(Iterable<Object?> rawEvents) {
  return <LedgerEvent>[
    for (final raw in rawEvents)
      if (raw is Map)
        LedgerEvent.fromJson(Map<String, Object?>.from(raw))
      else
        throw const FormatException('event entry must be a map'),
  ];
}
