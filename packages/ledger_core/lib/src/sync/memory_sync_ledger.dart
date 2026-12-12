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
  VersionVector contiguousVector() {
    final result = <String, int>{};
    final devices = <String>{
      ..._baseVector.keys,
      ..._ledger.allEvents().map((event) => event.deviceId),
    };
    for (final deviceId in devices) {
      result[deviceId] = _streamFor(deviceId).contiguous;
    }
    return result;
  }

  @override
  Map<String, List<SyncSeqGap>> gapRanges() {
    final result = <String, List<SyncSeqGap>>{};
    final devices = <String>{
      ..._baseVector.keys,
      ..._ledger.allEvents().map((event) => event.deviceId),
    };
    for (final deviceId in devices) {
      final gaps = _streamFor(deviceId).gaps;
      if (gaps.isNotEmpty) {
        result[deviceId] = gaps;
      }
    }
    return result;
  }

  @override
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  }) {
    final result = <LedgerEvent>[];
    for (final event in _ledger.allEvents()) {
      final deviceRanges = ranges[event.deviceId];
      if (deviceRanges == null) {
        continue;
      }
      for (final gap in deviceRanges) {
        if (gap.contains(event.seq)) {
          result.add(event);
          break;
        }
      }
    }
    result.sort((a, b) {
      final byDevice = a.deviceId.compareTo(b.deviceId);
      return byDevice != 0 ? byDevice : a.seq.compareTo(b.seq);
    });
    return result.take(limit).toList(growable: false);
  }

  _DeviceStream _streamFor(String deviceId) {
    final base = _baseVector[deviceId] ?? 0;
    final seqs = <int>[
      for (final event in _ledger.allEvents())
        if (event.deviceId == deviceId) event.seq,
    ]..sort();
    final seqSet = seqs.toSet();
    var contiguous = base;
    final gaps = <SyncSeqGap>[];
    var expected = base + 1;
    for (final seq in seqs) {
      if (seq < expected) {
        continue;
      }
      if (seq > expected) {
        gaps.add(
          SyncSeqGap(deviceId: deviceId, startSeq: expected, endSeq: seq - 1),
        );
      }
      expected = seq + 1;
    }
    // 计算从 base 起连续存在的前缀水位。
    while (true) {
      final next = contiguous + 1;
      if (seqSet.contains(next)) {
        contiguous = next;
      } else {
        break;
      }
    }
    return _DeviceStream(contiguous: contiguous, gaps: gaps);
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

final class _DeviceStream {
  const _DeviceStream({required this.contiguous, required this.gaps});

  final int contiguous;
  final List<SyncSeqGap> gaps;
}
