import '../event.dart';
import '../hlc.dart';
import '../projections/ledger_projection.dart';
import '../projections/projection_snapshot.dart';
import '../simulation/simulated_ledger.dart';
import 'sync_ledger.dart';

/// 纯内存 [SyncLedger] 实现。
///
/// 供确定性模拟器与协议测试使用：事件账本复用 [SimulatedLedger] 的
/// 幂等写入语义，投影可由事件全量重建，也可从快照恢复后回放尾部事件。
final class MemorySyncLedger implements SyncLedger {
  MemorySyncLedger({
    required this.storeId,
    required this.deviceId,
    Map<String, num> initialStock = const <String, num>{},
  }) : _initialStock = Map<String, num>.from(initialStock);

  @override
  final String storeId;

  @override
  final String deviceId;

  final SimulatedLedger _ledger = SimulatedLedger();
  final Map<String, num> _initialStock;

  VersionVector _baseVector = <String, int>{};
  Hlc? _baseWatermark;
  LedgerProjection? _projection;

  /// 当前事件账本中的全部事件。
  List<LedgerEvent> get events => _ledger.allEvents();

  int get eventCount => _ledger.length;

  List<LedgerConflict> get conflicts => _ledger.conflicts;

  /// 当前投影；未构建时从事件账本全量重建。
  LedgerProjection get projection {
    final current = _projection;
    if (current != null) {
      return current;
    }
    final rebuilt = LedgerProjection(initialStock: _initialStock)
      ..applyAll(_ledger.allEvents());
    _projection = rebuilt;
    return rebuilt;
  }

  @override
  VersionVector currentVector() {
    return _mergeVectors(_baseVector, _ledger.vector());
  }

  @override
  Hlc? currentHlcWatermark() {
    var watermark = _baseWatermark;
    for (final event in _ledger.allEvents()) {
      if (watermark == null || event.hlc.compareTo(watermark) > 0) {
        watermark = event.hlc;
      }
    }
    return watermark;
  }

  @override
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500}) {
    final missing = _ledger.allEvents().where((event) {
      final covered = vector[event.deviceId] ?? 0;
      return event.seq > covered;
    });
    return missing.take(limit).toList(growable: false);
  }

  @override
  int appendBatch(Iterable<LedgerEvent> events) {
    final list = events.toList(growable: false);
    final inserted = _ledger.appendAll(list);
    final current = _projection;
    if (current != null && inserted > 0) {
      if (_baseVector.isEmpty && _containsInventoryAdjust(list)) {
        _projection = LedgerProjection(initialStock: _initialStock)
          ..applyAll(_ledger.allEvents());
      } else {
        current.catchUp(list);
      }
    }
    return inserted;
  }

  @override
  LedgerProjectionSnapshot? latestSnapshot() {
    final snapshot = projection.snapshot();
    return snapshot.watermark == null ? null : snapshot;
  }

  @override
  void restoreSnapshot(LedgerProjectionSnapshot snapshot) {
    _baseVector = Map<String, int>.from(snapshot.vector);
    _baseWatermark = snapshot.watermark;
    _projection = LedgerProjection.fromSnapshot(snapshot);
  }

  bool _containsInventoryAdjust(List<LedgerEvent> events) {
    for (final event in events) {
      if (event.type == 'stock.moved' &&
          event.payload['direction'] == 'adjust') {
        return true;
      }
    }
    return false;
  }
}

VersionVector _mergeVectors(VersionVector left, VersionVector right) {
  final merged = Map<String, int>.from(left);
  for (final entry in right.entries) {
    final current = merged[entry.key] ?? 0;
    if (entry.value > current) {
      merged[entry.key] = entry.value;
    }
  }
  return merged;
}
