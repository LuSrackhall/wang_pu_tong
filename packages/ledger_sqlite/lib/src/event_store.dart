import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'event.dart';
import 'migrations.dart';

/// Result of a single append, including the time spent inside SQLite.
class AppendOutcome {
  const AppendOutcome({required this.inserted, required this.elapsedMicros});

  final bool inserted;
  final int elapsedMicros;
}

/// Append-only event store backed by SQLite.
///
/// Events are never updated or deleted. Duplicate `event_id` values are
/// ignored, which makes import and sync idempotent; `(device_id, seq)` is
/// unique to detect duplicated or missing sequence numbers.
class SqliteEventStore {
  SqliteEventStore(this._db) {
    migrateLedgerDatabase(_db);
  }

  final Database _db;

  Database get database => _db;

  /// Inserts [event] if its id is unknown. Returns whether a row was written.
  AppendOutcome append(StoredEvent event) {
    final stopwatch = Stopwatch()..start();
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
        event.receivedAt.millisecondsSinceEpoch,
        jsonEncode(event.payload),
      ],
    );
    stopwatch.stop();
    return AppendOutcome(
      inserted: _db.updatedRows > 0,
      elapsedMicros: stopwatch.elapsedMicroseconds,
    );
  }

  /// Appends a batch in one transaction and returns the inserted row count.
  ///
  /// When [assignLocalReceivedAt] is true, every event's `receivedAt` is
  /// replaced with the local ingestion time of this batch (one timestamp for
  /// the whole batch), which is what sync/import receivers must persist.
  int appendBatch(
    Iterable<StoredEvent> events, {
    bool assignLocalReceivedAt = false,
  }) {
    final batchReceivedAt = assignLocalReceivedAt
        ? DateTime.now().toUtc()
        : null;
    var inserted = 0;
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final original in events) {
        final event = batchReceivedAt == null
            ? original
            : original.copyWithReceivedAt(batchReceivedAt);
        if (append(event).inserted) {
          inserted++;
        }
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return inserted;
  }

  /// Allocates the next per-device sequence number.
  int nextSeq(String deviceId) {
    final rows = _db.select(
      'SELECT COALESCE(MAX(seq), 0) AS max_seq FROM events WHERE device_id = ?',
      <Object?>[deviceId],
    );
    return (rows.first['max_seq'] as int) + 1;
  }

  /// Creates and appends an event using the next local sequence number.
  ///
  /// [now] is only meant for deterministic tests; production callers omit it.
  StoredEvent appendNew({
    required String storeId,
    required String deviceId,
    required String type,
    required Map<String, Object?> payload,
    int schemaVersion = 1,
    DateTime? now,
  }) {
    final base = now ?? DateTime.now();
    final previous = _latestHlc(deviceId);
    final event = StoredEvent.create(
      storeId: storeId,
      deviceId: deviceId,
      seq: nextSeq(deviceId),
      type: type,
      schemaVersion: schemaVersion,
      hlc: Hlc.now(deviceId: deviceId, previous: previous, now: base),
      now: base,
      payload: payload,
    );
    append(event);
    return event;
  }

  /// Creates and appends [count] locally originated events with consecutive
  /// sequence numbers and strictly increasing HLC values.
  int appendNewBatch({
    required String storeId,
    required String deviceId,
    required int count,
    required String type,
    required Map<String, Object?> Function(int index) payloadBuilder,
    int schemaVersion = 1,
  }) {
    final base = DateTime.now();
    final startSeq = nextSeq(deviceId);
    var previous = _latestHlc(deviceId);
    final events = <StoredEvent>[];
    for (var index = 0; index < count; index++) {
      final hlc = Hlc.now(deviceId: deviceId, previous: previous, now: base);
      previous = hlc;
      events.add(
        StoredEvent.create(
          storeId: storeId,
          deviceId: deviceId,
          seq: startSeq + index,
          type: type,
          schemaVersion: schemaVersion,
          hlc: hlc,
          now: base,
          payload: payloadBuilder(index),
        ),
      );
    }
    return appendBatch(events);
  }

  /// Highest HLC currently stored for [deviceId], if any.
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

  VersionVector currentVector() {
    final rows = _db.select(
      'SELECT device_id, MAX(seq) AS max_seq FROM events GROUP BY device_id',
    );
    return <String, int>{
      for (final row in rows) row['device_id'] as String: row['max_seq'] as int,
    };
  }

  /// Events not covered by [vector], ordered by device and sequence.
  ///
  /// Devices absent from the vector are considered fully unseen, so all of
  /// their events are returned.
  List<StoredEvent> eventsAfter(VersionVector vector, {int limit = 500}) {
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
    final rows = _db.select(
      'SELECT * FROM events $where ORDER BY device_id ASC, seq ASC LIMIT ?',
      parameters,
    );
    return rows.map(_eventFromRow).toList(growable: false);
  }

  int count() {
    final rows = _db.select('SELECT COUNT(*) AS total FROM events');
    return rows.first['total'] as int;
  }

  List<StoredEvent> latest({int limit = 100}) {
    final rows = _db.select(
      'SELECT * FROM events ORDER BY received_at_ms DESC LIMIT ?',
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

  void setMeta(String key, String value) {
    _db.execute(
      '''
INSERT INTO ledger_meta (key, value) VALUES (?, ?)
ON CONFLICT (key) DO UPDATE SET value = excluded.value
''',
      <Object?>[key, value],
    );
  }

  void recordImportBatch({
    required String batchId,
    required String source,
    required int eventCount,
    required int duplicateCount,
    String? contentHash,
  }) {
    _db.execute(
      '''
INSERT INTO import_batches (
  batch_id, source, imported_at_ms, event_count, duplicate_count, content_hash
) VALUES (?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        batchId,
        source,
        DateTime.now().millisecondsSinceEpoch,
        eventCount,
        duplicateCount,
        contentHash,
      ],
    );
  }

  void close() => _db.dispose();

  StoredEvent _eventFromRow(Row row) {
    return StoredEvent(
      eventId: row['event_id'] as String,
      storeId: row['store_id'] as String,
      deviceId: row['device_id'] as String,
      seq: row['seq'] as int,
      type: row['type'] as String,
      schemaVersion: row['schema_version'] as int,
      hlc: Hlc(
        physical: row['hlc_physical'] as int,
        logical: row['hlc_logical'] as int,
        deviceId: row['device_id'] as String,
      ),
      occurredAt: DateTime.fromMillisecondsSinceEpoch(
        row['occurred_at_ms'] as int,
        isUtc: true,
      ),
      receivedAt: DateTime.fromMillisecondsSinceEpoch(
        row['received_at_ms'] as int,
        isUtc: true,
      ),
      payload:
          jsonDecode(row['payload_json'] as String) as Map<String, Object?>,
    );
  }
}
