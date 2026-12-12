import '../event.dart';
import '../import_export/ledger_importer.dart';

/// 设备 ID 到已见最大 seq 的版本向量。
typedef VersionVector = Map<String, int>;

/// `(device_id, seq)` 上出现两个不同 event_id 时记录的唯一性冲突。
class LedgerConflict {
  const LedgerConflict({
    required this.deviceId,
    required this.seq,
    required this.existingEventId,
    required this.incomingEventId,
  });

  final String deviceId;
  final int seq;
  final String existingEventId;
  final String incomingEventId;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'seq': seq,
    'existing_event_id': existingEventId,
    'incoming_event_id': incomingEventId,
  };
}

/// 模拟器使用的内存事件账本。
///
/// 语义与 SQLite 事件存储保持一致：按 `event_id` 幂等去重、
/// `(device_id, seq)` 唯一、只增不删。
class SimulatedLedger implements ImportTarget, EventContentHashTarget {
  final Map<String, LedgerEvent> _eventsById = <String, LedgerEvent>{};
  final Map<String, String> _eventIdByDeviceSeq = <String, String>{};
  final Map<String, int> _maxSeqByDevice = <String, int>{};
  final List<LedgerConflict> _conflicts = <LedgerConflict>[];

  int get length => _eventsById.length;

  List<LedgerConflict> get conflicts => List.unmodifiable(_conflicts);

  bool contains(String eventId) => _eventsById.containsKey(eventId);

  /// 写入一条事件；重复 `event_id` 或 `(device_id, seq)` 冲突时返回 0。
  int append(LedgerEvent event) {
    final existing = _eventsById[event.eventId];
    if (existing != null) {
      return 0;
    }
    final deviceSeqKey = '${event.deviceId}\u0000${event.seq}';
    final owner = _eventIdByDeviceSeq[deviceSeqKey];
    if (owner != null && owner != event.eventId) {
      _conflicts.add(
        LedgerConflict(
          deviceId: event.deviceId,
          seq: event.seq,
          existingEventId: owner,
          incomingEventId: event.eventId,
        ),
      );
      return 0;
    }
    _eventsById[event.eventId] = event;
    _eventIdByDeviceSeq[deviceSeqKey] = event.eventId;
    final currentMax = _maxSeqByDevice[event.deviceId] ?? 0;
    if (event.seq > currentMax) {
      _maxSeqByDevice[event.deviceId] = event.seq;
    }
    return 1;
  }

  /// 批量写入，返回实际插入的行数。
  int appendAll(Iterable<LedgerEvent> events) {
    var inserted = 0;
    for (final event in events) {
      inserted += append(event);
    }
    return inserted;
  }

  @override
  Set<String> existingEventIds(Iterable<String> eventIds) {
    final existing = <String>{};
    for (final eventId in eventIds) {
      if (_eventsById.containsKey(eventId)) {
        existing.add(eventId);
      }
    }
    return existing;
  }

  @override
  String? eventIdForSequence(String deviceId, int seq) =>
      _eventIdByDeviceSeq['$deviceId\u0000$seq'];

  @override
  int appendImportedBatch(Iterable<LedgerEvent> events) => appendAll(events);

  @override
  Map<String, String> eventContentHashes(Iterable<String> eventIds) {
    final hashes = <String, String>{};
    for (final eventId in eventIds) {
      final event = _eventsById[eventId];
      if (event != null) {
        hashes[eventId] = computeLedgerEventContentHash(event.toJson());
      }
    }
    return hashes;
  }

  /// 当前版本向量：每台设备已见最大 seq。
  VersionVector vector() {
    final deviceIds = _maxSeqByDevice.keys.toList()..sort();
    return <String, int>{
      for (final deviceId in deviceIds) deviceId: _maxSeqByDevice[deviceId]!,
    };
  }

  /// 按 `(device_id, seq)` 升序返回版本向量未覆盖的事件。
  List<LedgerEvent> eventsMissingFrom(VersionVector vector) {
    final events =
        _eventsById.values
            .where((event) => event.seq > (vector[event.deviceId] ?? 0))
            .toList(growable: false)
          ..sort((left, right) {
            final deviceOrder = left.deviceId.compareTo(right.deviceId);
            if (deviceOrder != 0) {
              return deviceOrder;
            }
            return left.seq.compareTo(right.seq);
          });
    return events;
  }

  /// 按 `(device_id, seq)` 升序返回全部事件。
  List<LedgerEvent> allEvents() {
    final events = _eventsById.values.toList(growable: false)
      ..sort((left, right) {
        final deviceOrder = left.deviceId.compareTo(right.deviceId);
        if (deviceOrder != 0) {
          return deviceOrder;
        }
        return left.seq.compareTo(right.seq);
      });
    return events;
  }

  /// 升序返回全部 event_id。
  List<String> eventIds() => _eventsById.keys.toList(growable: false)..sort();

  int maxSeqFor(String deviceId) => _maxSeqByDevice[deviceId] ?? 0;

  /// 事件集合的内容哈希：FNV-1a 32 位，覆盖排序后的 event_id 与事件类型。
  String contentHash() {
    var hash = 0x811C9DC5;
    for (final event in allEvents()) {
      hash = _fnvMix(hash, event.eventId);
      hash = _fnvMix(hash, event.type);
      hash = _fnvMix(hash, '${event.deviceId}:${event.seq}');
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}

int _fnvMix(int hash, String value) {
  var result = hash;
  for (final codeUnit in value.codeUnits) {
    result ^= codeUnit;
    result = (result * 0x01000193) & 0xFFFFFFFF;
  }
  return result;
}
