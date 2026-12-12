import 'dart:convert';
import 'dart:math' as math;

import 'package:sqlite3/sqlite3.dart';

import 'event.dart';
import 'migrations.dart';

/// 单次 append 的结果，包含是否实际写入以及 SQLite 内耗时。
class AppendOutcome {
  const AppendOutcome({required this.inserted, required this.elapsedMicros});

  final bool inserted;
  final int elapsedMicros;
}

/// 一条导入批次记录，用于导入报告与人工核对。
class ImportBatchRecord {
  const ImportBatchRecord({
    required this.batchId,
    required this.source,
    required this.importedAt,
    required this.eventCount,
    required this.duplicateCount,
    required this.contentHash,
  });

  final String batchId;
  final String source;
  final DateTime importedAt;
  final int eventCount;
  final int duplicateCount;
  final String? contentHash;
}

/// 一条投影快照记录。
///
/// 快照仅用于加速恢复，事件账本始终是权威数据源。
class SnapshotRecord {
  const SnapshotRecord({
    required this.snapshotId,
    required this.projection,
    required this.watermark,
    required this.vector,
    required this.schemaVersion,
    required this.contentHash,
    required this.state,
    required this.createdAt,
  });

  final String snapshotId;
  final String projection;

  /// 生成快照时已见的最大 HLC。
  final Hlc watermark;

  /// 生成快照时的版本向量。
  final VersionVector vector;

  final int schemaVersion;
  final String contentHash;
  final Map<String, Object?> state;
  final DateTime createdAt;
}

/// 基于 SQLite 的 append-only 事件存储。
///
/// 事件只增不删不改。重复 `event_id` 写入会被幂等忽略，使导入与同步可以
/// 安全重试；`(device_id, seq)` 唯一约束用于发现重复或缺失的序列号。
class SqliteEventStore
    implements
        ImportTarget,
        ImportBatchRecorder,
        StoreIdentityTarget,
        EventContentHashTarget {
  SqliteEventStore(this._db) {
    migrateLedgerDatabase(_db);
  }

  final Database _db;

  Database get database => _db;

  /// 写入单个事件；若 `event_id` 已存在则忽略并返回 `inserted=false`。
  AppendOutcome append(DomainEvent event) {
    final stopwatch = Stopwatch()..start();
    var inserted = false;
    // 调用方可能已开启事务（如收银提交需要事件与草稿表原子写入），
    // 此时复用外层事务，不能再嵌套 BEGIN。
    final bool ownsTransaction = _db.autocommit;
    if (ownsTransaction) {
      _db.execute('BEGIN IMMEDIATE');
    }
    try {
      inserted = _insert(event);
      if (inserted) {
        _rebuildStreamStateForDevice(event.deviceId);
        _advanceLocalHlcTo(event.hlc);
      }
      if (ownsTransaction) {
        _db.execute('COMMIT');
      }
    } catch (_) {
      if (ownsTransaction) {
        _db.execute('ROLLBACK');
      }
      rethrow;
    }
    stopwatch.stop();
    return AppendOutcome(
      inserted: inserted,
      elapsedMicros: stopwatch.elapsedMicroseconds,
    );
  }

  /// 在单个事务内批量写入事件，返回实际插入的行数。
  ///
  /// 当 [assignLocalReceivedAt] 为 true 时，整批事件统一使用本次入库时间作为
  /// `received_at`，这是同步/导入接收方必须保留的本地观测时间。
  int appendBatch(
    Iterable<DomainEvent> events, {
    bool assignLocalReceivedAt = false,
  }) {
    final batchReceivedAt = assignLocalReceivedAt
        ? DateTime.now().toUtc()
        : null;
    final eventList = events.toList(growable: false);
    var inserted = 0;
    final affectedDevices = <String>{};
    final receivedHlcs = <DomainEvent>[];
    final bool ownsTransaction = _db.autocommit;
    if (ownsTransaction) {
      _db.execute('BEGIN IMMEDIATE');
    }
    try {
      for (final event in eventList) {
        if (_insert(event, receivedAt: batchReceivedAt)) {
          inserted++;
          affectedDevices.add(event.deviceId);
          receivedHlcs.add(event);
        }
      }
      for (final deviceId in affectedDevices) {
        _rebuildStreamStateForDevice(deviceId);
      }
      _receiveHlc(receivedHlcs);
      if (ownsTransaction) {
        _db.execute('COMMIT');
      }
    } catch (_) {
      if (ownsTransaction) {
        _db.execute('ROLLBACK');
      }
      rethrow;
    }
    return inserted;
  }

  @override
  Set<String> existingEventIds(Iterable<String> eventIds) {
    final ids = eventIds.toSet().toList(growable: false);
    final existing = <String>{};
    const chunkSize = 500;
    for (var start = 0; start < ids.length; start += chunkSize) {
      final end = math.min(start + chunkSize, ids.length);
      final chunk = ids.sublist(start, end);
      final placeholders = List<String>.filled(chunk.length, '?').join(', ');
      final rows = _db.select(
        'SELECT event_id FROM events WHERE event_id IN ($placeholders)',
        chunk,
      );
      existing.addAll(rows.map((row) => row['event_id'] as String));
    }
    return existing;
  }

  @override
  String? eventIdForSequence(String deviceId, int seq) {
    final rows = _db.select(
      'SELECT event_id FROM events WHERE device_id = ? AND seq = ?',
      <Object?>[deviceId, seq],
    );
    return rows.isEmpty ? null : rows.first['event_id'] as String;
  }

  @override
  int appendImportedBatch(Iterable<LedgerEvent> events) =>
      appendBatch(events, assignLocalReceivedAt: true);

  bool _insert(DomainEvent event, {DateTime? receivedAt}) {
    _db.execute(
      '''
INSERT INTO events (
  event_id, store_id, device_id, seq, type, schema_version,
  hlc_physical, hlc_logical, occurred_at_ms, received_at_ms, payload_json
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (event_id) DO NOTHING
''',
      <Object?>[
        event.eventId,
        event.storeId,
        event.deviceId,
        event.seq,
        event.type,
        event.schemaVersion,
        event.hlc.physical,
        event.hlc.logical,
        event.occurredAt.millisecondsSinceEpoch,
        (receivedAt ?? event.receivedAt).millisecondsSinceEpoch,
        jsonEncode(event.payload),
      ],
    );
    return _db.updatedRows > 0;
  }

  /// 分配指定设备的下一序号（已存储的最大 seq + 1）。
  int nextSeq(String deviceId) {
    final rows = _db.select(
      'SELECT COALESCE(MAX(seq), 0) AS max_seq FROM events WHERE device_id = ?',
      <Object?>[deviceId],
    );
    return (rows.first['max_seq'] as int) + 1;
  }

  /// 使用下一本地序号创建并追加一个事件。
  ///
  /// [now] 仅用于确定性测试；生产调用应省略。
  LedgerEvent appendNew({
    required String storeId,
    required String deviceId,
    required String type,
    required Map<String, Object?> payload,
    int? schemaVersion,
    DateTime? now,
  }) {
    final base = now ?? DateTime.now();
    final previous = _localClock(deviceId);
    final event = LedgerEvent.create(
      storeId: storeId,
      deviceId: deviceId,
      seq: nextSeq(deviceId),
      type: type,
      payload: payload,
      schemaVersion: schemaVersion,
      hlc: Hlc.now(deviceId: deviceId, previous: previous, now: base),
      now: base,
    );
    append(event);
    return event;
  }

  /// 创建并追加 [count] 条本地事件，序号连续、HLC 严格递增。
  int appendNewBatch({
    required String storeId,
    required String deviceId,
    required int count,
    required String type,
    required Map<String, Object?> Function(int index) payloadBuilder,
    int? schemaVersion,
  }) {
    final base = DateTime.now();
    final startSeq = nextSeq(deviceId);
    var previous = _localClock(deviceId);
    final events = <LedgerEvent>[];
    for (var index = 0; index < count; index++) {
      final hlc = Hlc.now(deviceId: deviceId, previous: previous, now: base);
      previous = hlc;
      events.add(
        LedgerEvent.create(
          storeId: storeId,
          deviceId: deviceId,
          seq: startSeq + index,
          type: type,
          payload: payloadBuilder(index),
          schemaVersion: schemaVersion,
          hlc: hlc,
          now: base,
        ),
      );
    }
    return appendBatch(events);
  }

  /// 指定设备已存储的最大 HLC，若该设备尚无事件则返回 null。
  Hlc? _latestHlc(String deviceId) {
    final rows = _db.select(
      '''
SELECT hlc_physical, hlc_logical FROM events
WHERE device_id = ?
ORDER BY hlc_physical DESC, hlc_logical DESC
LIMIT 1
''',
      <Object?>[deviceId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.first;
    return Hlc(
      physical: row['hlc_physical'] as int,
      logical: row['hlc_logical'] as int,
      deviceId: deviceId,
    );
  }

  /// 本地 HLC 水位 = max(持久化状态, 该设备已存储的最大 HLC)。
  Hlc? _localClock(String deviceId) {
    final physical = int.tryParse(meta('hlc.physical') ?? '');
    final logical = int.tryParse(meta('hlc.logical') ?? '');
    final latest = _latestHlc(deviceId);
    Hlc? persisted;
    if (physical != null && logical != null) {
      persisted = Hlc(physical: physical, logical: logical, deviceId: deviceId);
    }
    if (persisted == null) {
      return latest;
    }
    if (latest == null) {
      return persisted;
    }
    return latest.compareTo(persisted) > 0 ? latest : persisted;
  }

  /// 接收远端事件后按 HLC receive 规则推进本地时钟并持久化。
  void _receiveHlc(Iterable<DomainEvent> events) {
    Hlc? maxRemote;
    for (final event in events) {
      if (maxRemote == null || event.hlc.compareTo(maxRemote) > 0) {
        maxRemote = event.hlc;
      }
    }
    if (maxRemote == null) {
      return;
    }
    final localDeviceId = meta('device_id') ?? maxRemote.deviceId;
    final local = _localClock(localDeviceId);
    final Hlc received;
    if (local == null) {
      received = maxRemote;
    } else {
      final nowMs = math.max(local.physical, maxRemote.physical);
      received = Hlc.receive(
        local: local,
        remote: maxRemote,
        deviceId: localDeviceId,
        now: DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true),
      );
    }
    _persistHlc(received);
  }

  /// 把本地 HLC 水位推进到至少 [hlc]（本地事件生成路径使用）。
  void _advanceLocalHlcTo(Hlc hlc) {
    final physical = int.tryParse(meta('hlc.physical') ?? '');
    final logical = int.tryParse(meta('hlc.logical') ?? '');
    if (physical != null && logical != null) {
      final current = Hlc(
        physical: physical,
        logical: logical,
        deviceId: hlc.deviceId,
      );
      if (current.compareTo(hlc) >= 0) {
        return;
      }
    }
    _persistHlc(hlc);
  }

  void _persistHlc(Hlc hlc) {
    setMeta('hlc.physical', '${hlc.physical}');
    setMeta('hlc.logical', '${hlc.logical}');
  }

  void _rebuildStreamStateForDevice(String deviceId) {
    final rows = _db.select(
      'SELECT seq FROM events WHERE device_id = ? ORDER BY seq ASC',
      <Object?>[deviceId],
    );
    final seqs = <int>[for (final row in rows) row['seq'] as int];
    var contiguous = 0;
    for (final seq in seqs) {
      if (seq == contiguous + 1) {
        contiguous = seq;
      } else if (seq > contiguous + 1) {
        break;
      }
    }
    _db.execute(
      '''
INSERT INTO sync_streams (device_id, contiguous_seq) VALUES (?, ?)
ON CONFLICT (device_id) DO UPDATE SET contiguous_seq = excluded.contiguous_seq
''',
      <Object?>[deviceId, contiguous],
    );
    _db.execute('DELETE FROM sync_gaps WHERE device_id = ?', <Object?>[
      deviceId,
    ]);
    var expected = contiguous + 1;
    for (final seq in seqs) {
      if (seq < expected) {
        continue;
      }
      if (seq > expected) {
        _db.execute(
          'INSERT INTO sync_gaps (device_id, start_seq, end_seq) VALUES (?, ?, ?)',
          <Object?>[deviceId, expected, seq - 1],
        );
      }
      expected = seq + 1;
    }
  }

  /// 连续前缀水位：设备 ID -> 从 seq 1 起连续存在的最大的 N。
  VersionVector contiguousVector() {
    final rows = _db.select(
      'SELECT device_id, contiguous_seq FROM sync_streams',
    );
    return <String, int>{
      for (final row in rows)
        row['device_id'] as String: row['contiguous_seq'] as int,
    };
  }

  /// 本端已知缺口区间，按设备分组。
  Map<String, List<SyncSeqGap>> gapRanges() {
    final rows = _db.select(
      'SELECT device_id, start_seq, end_seq FROM sync_gaps '
      'ORDER BY device_id ASC, start_seq ASC',
    );
    final result = <String, List<SyncSeqGap>>{};
    for (final row in rows) {
      final deviceId = row['device_id'] as String;
      result
          .putIfAbsent(deviceId, () => <SyncSeqGap>[])
          .add(
            SyncSeqGap(
              deviceId: deviceId,
              startSeq: row['start_seq'] as int,
              endSeq: row['end_seq'] as int,
            ),
          );
    }
    return result;
  }

  /// 指定设备从 [afterSeq] 起连续存在的前缀水位。
  int contiguousSeqForDevice(String deviceId, {int afterSeq = 0}) {
    final rows = _db.select(
      'SELECT seq FROM events WHERE device_id = ? AND seq > ? ORDER BY seq ASC',
      <Object?>[deviceId, afterSeq],
    );
    var contiguous = afterSeq;
    for (final row in rows) {
      final seq = row['seq'] as int;
      if (seq == contiguous + 1) {
        contiguous = seq;
      } else if (seq > contiguous + 1) {
        break;
      }
    }
    return contiguous;
  }

  /// 指定设备从 [afterSeq] 起的缺口区间。
  List<SyncSeqGap> gapRangesForDevice(String deviceId, {int afterSeq = 0}) {
    final rows = _db.select(
      'SELECT seq FROM events WHERE device_id = ? AND seq > ? ORDER BY seq ASC',
      <Object?>[deviceId, afterSeq],
    );
    final gaps = <SyncSeqGap>[];
    var expected = afterSeq + 1;
    for (final row in rows) {
      final seq = row['seq'] as int;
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
    return gaps;
  }

  /// 事件账本中出现过的全部设备 ID。
  List<String> deviceIds() {
    final rows = _db.select(
      'SELECT DISTINCT device_id FROM events ORDER BY device_id ASC',
    );
    return <String>[for (final row in rows) row['device_id'] as String];
  }

  /// 返回指定设备/seq 区间内的事件，供同步补拉。
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  }) {
    final clauses = <String>[];
    final parameters = <Object?>[];
    for (final entry in ranges.entries) {
      for (final gap in entry.value) {
        clauses.add('(device_id = ? AND seq BETWEEN ? AND ?)');
        parameters
          ..add(entry.key)
          ..add(gap.startSeq)
          ..add(gap.endSeq);
      }
    }
    if (clauses.isEmpty) {
      return const <LedgerEvent>[];
    }
    parameters.add(limit);
    final rows = _db.select(
      'SELECT * FROM events WHERE ${clauses.join(' OR ')} '
      'ORDER BY device_id ASC, seq ASC LIMIT ?',
      parameters,
    );
    return rows.map(_eventFromRow).toList(growable: false);
  }

  /// 当前版本向量：每台设备已存储的最大 seq。
  VersionVector currentVector() {
    final rows = _db.select(
      'SELECT device_id, MAX(seq) AS max_seq FROM events GROUP BY device_id',
    );
    return <String, int>{
      for (final row in rows) row['device_id'] as String: row['max_seq'] as int,
    };
  }

  /// 全库已见的 HLC 水位，用于同步握手。
  Hlc? currentHlcWatermark() {
    final rows = _db.select('''
SELECT hlc_physical, hlc_logical, device_id FROM events
ORDER BY hlc_physical DESC, hlc_logical DESC, device_id DESC
LIMIT 1
''');
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.first;
    return Hlc(
      physical: row['hlc_physical'] as int,
      logical: row['hlc_logical'] as int,
      deviceId: row['device_id'] as String,
    );
  }

  /// 返回版本向量未覆盖的事件，按设备与 seq 升序排列。
  ///
  /// 未出现在向量中的设备视为完全未见，会返回其全部事件。
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500}) {
    final rows = _selectEventRows(vector, limit);
    return rows.map(_eventFromRow).toList(growable: false);
  }

  /// [eventsAfter] 的原始 JSON 版本，供同步服务转发。
  ///
  /// 与 [eventsAfter] 不同，本方法不解析领域对象，因此也能转发当前构建
  /// 尚不支持的事件版本（接收方会按协议拒绝）。
  List<Map<String, Object?>> eventsAfterJson(
    VersionVector vector, {
    int limit = 500,
  }) {
    final rows = _selectEventRows(vector, limit);
    return rows.map(_eventToJson).toList(growable: false);
  }

  ResultSet _selectEventRows(VersionVector vector, int limit) {
    final clauses = <String>[];
    final parameters = <Object?>[];
    if (vector.isNotEmpty) {
      final placeholders = List<String>.filled(vector.length, '?').join(', ');
      clauses.add('device_id NOT IN ($placeholders)');
      parameters.addAll(vector.keys);
    }
    for (final entry in vector.entries) {
      clauses.add('(device_id = ? AND seq > ?)');
      parameters
        ..add(entry.key)
        ..add(entry.value);
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' OR ')}';
    parameters.add(limit);
    return _db.select(
      'SELECT * FROM events $where ORDER BY device_id ASC, seq ASC LIMIT ?',
      parameters,
    );
  }

  /// 按 HLC 升序返回 [after] 之后的事件；[after] 为空时从头返回。
  List<LedgerEvent> eventsByHlc({Hlc? after, int limit = 500}) {
    final List<Object?> parameters;
    final String where;
    if (after == null) {
      where = '';
      parameters = <Object?>[];
    } else {
      where =
          'WHERE (hlc_physical > ? OR '
          '(hlc_physical = ? AND hlc_logical > ?) OR '
          '(hlc_physical = ? AND hlc_logical = ? AND device_id > ?))';
      parameters = <Object?>[
        after.physical,
        after.physical,
        after.logical,
        after.physical,
        after.logical,
        after.deviceId,
      ];
    }
    parameters.add(limit);
    final rows = _db.select('''
SELECT * FROM events $where
ORDER BY hlc_physical ASC, hlc_logical ASC, device_id ASC LIMIT ?
''', parameters);
    return rows.map(_eventFromRow).toList(growable: false);
  }

  /// 按设备返回 seq 大于 [afterSeq] 的事件。
  List<LedgerEvent> eventsForDevice(
    String deviceId, {
    int afterSeq = 0,
    int limit = 500,
  }) {
    final rows = _db.select(
      '''
SELECT * FROM events WHERE device_id = ? AND seq > ?
ORDER BY seq ASC LIMIT ?
''',
      <Object?>[deviceId, afterSeq, limit],
    );
    return rows.map(_eventFromRow).toList(growable: false);
  }

  int count() {
    final rows = _db.select('SELECT COUNT(*) AS total FROM events');
    return rows.first['total'] as int;
  }

  List<LedgerEvent> latest({int limit = 100}) {
    final rows = _db.select(
      '''
SELECT * FROM events
ORDER BY received_at_ms DESC, hlc_physical DESC, hlc_logical DESC
LIMIT ?
''',
      <Object?>[limit],
    );
    return rows.map(_eventFromRow).toList(growable: false);
  }

  String? meta(String key) {
    final rows = _db.select(
      'SELECT value FROM ledger_meta WHERE key = ?',
      <Object?>[key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  /// 本地店铺 ID；未配置时返回 null。
  @override
  String? get storeId => meta('store_id');

  /// 在本地店铺 ID 为空时采纳导入包的店铺 ID。
  @override
  void adoptStoreId(String storeId) {
    final String? current = meta('store_id');
    if (current == null || current.isEmpty) {
      setMeta('store_id', storeId);
    }
  }

  /// 已有事件的内容哈希（按事件 JSON 规范化计算），用于导入冲突识别。
  @override
  Map<String, String> eventContentHashes(Iterable<String> eventIds) {
    final ids = eventIds.toSet().toList(growable: false);
    final hashes = <String, String>{};
    const chunkSize = 500;
    for (var start = 0; start < ids.length; start += chunkSize) {
      final end = math.min(start + chunkSize, ids.length);
      final chunk = ids.sublist(start, end);
      final placeholders = List<String>.filled(chunk.length, '?').join(', ');
      final rows = _db.select(
        'SELECT * FROM events WHERE event_id IN ($placeholders)',
        chunk,
      );
      for (final row in rows) {
        final eventId = row['event_id'] as String;
        hashes[eventId] = computeLedgerEventContentHash(_eventToJson(row));
      }
    }
    return hashes;
  }

  void setMeta(String key, String value) {
    _db.execute(
      '''
INSERT INTO ledger_meta (key, value) VALUES (?, ?)
ON CONFLICT (key) DO UPDATE SET value = excluded.value
''',
      <Object?>[key, value],
    );
  }

  /// 记录一次导入批次；同一 `batch_id` 重复记录会被幂等忽略。
  @override
  bool recordImportBatch({
    required String batchId,
    required String source,
    required int eventCount,
    required int duplicateCount,
    String? contentHash,
    DateTime? importedAt,
  }) {
    _db.execute(
      '''
INSERT INTO import_batches (
  batch_id, source, imported_at_ms, event_count, duplicate_count, content_hash
) VALUES (?, ?, ?, ?, ?, ?)
ON CONFLICT (batch_id) DO NOTHING
''',
      <Object?>[
        batchId,
        source,
        (importedAt ?? DateTime.now()).millisecondsSinceEpoch,
        eventCount,
        duplicateCount,
        contentHash,
      ],
    );
    return _db.updatedRows > 0;
  }

  ImportBatchRecord? importBatch(String batchId) {
    final rows = _db.select(
      'SELECT * FROM import_batches WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.isEmpty ? null : _importBatchFromRow(rows.first);
  }

  List<ImportBatchRecord> importBatches({int limit = 50}) {
    final rows = _db.select(
      'SELECT * FROM import_batches ORDER BY imported_at_ms DESC LIMIT ?',
      <Object?>[limit],
    );
    return rows.map(_importBatchFromRow).toList(growable: false);
  }

  /// 保存一条投影快照；同一 `snapshot_id` 重复保存会用最新内容替换旧快照。
  bool saveSnapshot({
    required String snapshotId,
    required String projection,
    required Hlc watermark,
    required VersionVector vector,
    required int schemaVersion,
    required String contentHash,
    required Map<String, Object?> state,
    DateTime? createdAt,
  }) {
    _db.execute(
      '''
INSERT INTO snapshots (
  snapshot_id, projection, hlc_physical, hlc_logical, hlc_device_id,
  vector_json, schema_version, content_hash, state_json, created_at_ms
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (snapshot_id) DO UPDATE SET
  projection = excluded.projection,
  hlc_physical = excluded.hlc_physical,
  hlc_logical = excluded.hlc_logical,
  hlc_device_id = excluded.hlc_device_id,
  vector_json = excluded.vector_json,
  schema_version = excluded.schema_version,
  content_hash = excluded.content_hash,
  state_json = excluded.state_json,
  created_at_ms = excluded.created_at_ms
''',
      <Object?>[
        snapshotId,
        projection,
        watermark.physical,
        watermark.logical,
        watermark.deviceId,
        jsonEncode(vector),
        schemaVersion,
        contentHash,
        jsonEncode(state),
        (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
    return _db.updatedRows > 0;
  }

  /// 返回指定投影按 HLC 水位最新的快照。
  SnapshotRecord? latestSnapshot(String projection) {
    final rows = _db.select(
      '''
SELECT * FROM snapshots WHERE projection = ?
ORDER BY hlc_physical DESC, hlc_logical DESC, hlc_device_id DESC,
         created_at_ms DESC
LIMIT 1
''',
      <Object?>[projection],
    );
    return rows.isEmpty ? null : _snapshotFromRow(rows.first);
  }

  void close() => _db.dispose();

  LedgerEvent _eventFromRow(Row row) => LedgerEvent.fromJson(_eventToJson(row));

  Map<String, Object?> _eventToJson(Row row) {
    return <String, Object?>{
      'event_id': row['event_id'] as String,
      'store_id': row['store_id'] as String,
      'device_id': row['device_id'] as String,
      'seq': row['seq'] as int,
      'type': row['type'] as String,
      'schema_version': row['schema_version'] as int,
      'hlc': <String, Object?>{
        'physical': row['hlc_physical'] as int,
        'logical': row['hlc_logical'] as int,
        'device_id': row['device_id'] as String,
      },
      'occurred_at': DateTime.fromMillisecondsSinceEpoch(
        row['occurred_at_ms'] as int,
        isUtc: true,
      ).toIso8601String(),
      'received_at': DateTime.fromMillisecondsSinceEpoch(
        row['received_at_ms'] as int,
        isUtc: true,
      ).toIso8601String(),
      'payload': jsonDecode(row['payload_json'] as String),
    };
  }

  ImportBatchRecord _importBatchFromRow(Row row) {
    return ImportBatchRecord(
      batchId: row['batch_id'] as String,
      source: row['source'] as String,
      importedAt: DateTime.fromMillisecondsSinceEpoch(
        row['imported_at_ms'] as int,
        isUtc: true,
      ),
      eventCount: row['event_count'] as int,
      duplicateCount: row['duplicate_count'] as int,
      contentHash: row['content_hash'] as String?,
    );
  }

  SnapshotRecord _snapshotFromRow(Row row) {
    final vectorJson =
        jsonDecode(row['vector_json'] as String) as Map<String, Object?>;
    return SnapshotRecord(
      snapshotId: row['snapshot_id'] as String,
      projection: row['projection'] as String,
      watermark: Hlc(
        physical: row['hlc_physical'] as int,
        logical: row['hlc_logical'] as int,
        deviceId: row['hlc_device_id'] as String,
      ),
      vector: <String, int>{
        for (final entry in vectorJson.entries)
          entry.key: (entry.value as num).toInt(),
      },
      schemaVersion: row['schema_version'] as int,
      contentHash: row['content_hash'] as String,
      state: Map<String, Object?>.from(
        jsonDecode(row['state_json'] as String) as Map,
      ),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at_ms'] as int,
        isUtc: true,
      ),
    );
  }
}
