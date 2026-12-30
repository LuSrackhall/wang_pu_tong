import 'dart:convert';

import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

void main() {
  late SqliteEventStore store;

  setUp(() {
    store = SqliteEventStore(sqlite3.openInMemory());
  });

  tearDown(() {
    store.close();
  });

  test('appendNew assigns monotonic per-device sequence numbers', () {
    final first = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final second = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(1),
    );
    final otherDevice = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _movementPayload(2),
    );

    expect(first.seq, 1);
    expect(second.seq, 2);
    expect(otherDevice.seq, 1);
    expect(store.currentVector(), <String, int>{'device-a': 2, 'device-b': 1});
  });

  test('duplicate event ids are ignored idempotently', () {
    const eventId = '01930000-0000-7000-8000-000000000001';
    final event = LedgerEvent.create(
      eventId: eventId,
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: 1,
      type: 'stock.moved',
      payload: _movementPayload(1),
    );

    expect(store.append(event).inserted, isTrue);
    expect(store.append(event).inserted, isFalse);
    expect(store.count(), 1);
  });

  test('device sequence numbers are unique', () {
    final first = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final conflicting = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: first.seq,
      type: 'stock.moved',
      payload: _movementPayload(1),
    );

    expect(() => store.append(conflicting), throwsA(isA<SqliteException>()));
  });

  test('eventsAfter returns only events beyond the version vector', () {
    for (var index = 0; index < 5; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }
    for (var index = 0; index < 3; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-b',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    final missing = store.eventsAfter(<String, int>{'device-a': 3});

    expect(missing.map((event) => '${event.deviceId}:${event.seq}'), <String>[
      'device-a:4',
      'device-a:5',
      'device-b:1',
      'device-b:2',
      'device-b:3',
    ]);
  });

  test('eventsAfter supports an empty vector and a result limit', () {
    for (var index = 0; index < 7; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    expect(store.eventsAfter(<String, int>{}).length, 7);
    expect(store.eventsAfter(<String, int>{}, limit: 3).length, 3);
  });

  test('batch append is transactional and reports inserted rows', () {
    final events = <LedgerEvent>[
      for (var index = 0; index < 50; index++)
        LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: index + 1,
          type: 'stock.moved',
          payload: _movementPayload(index),
        ),
    ];

    expect(store.appendBatch(events), 50);
    expect(store.appendBatch(events), 0);
    expect(store.count(), 50);
  });

  test('batch append rolls back on a conflicting event', () {
    final existing = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final conflicting = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: existing.seq,
      type: 'stock.moved',
      payload: _movementPayload(1),
    );

    expect(
      () => store.appendBatch(<LedgerEvent>[existing, conflicting]),
      throwsA(isA<SqliteException>()),
    );
    expect(store.count(), 1);
  });

  test('appendNew keeps HLC strictly increasing within one millisecond', () {
    final base = DateTime.utc(2026, 1, 1, 12, 0, 0, 500);
    LedgerEvent appendAt(DateTime now, int index) => store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(index),
      now: now,
    );

    final first = appendAt(base, 0);
    final second = appendAt(base, 1);
    final third = appendAt(base, 2);

    expect(first.hlc.physical, base.millisecondsSinceEpoch);
    expect(second.hlc.physical, base.millisecondsSinceEpoch);
    expect(third.hlc.physical, base.millisecondsSinceEpoch);
    expect(
      <int>[first.hlc.logical, second.hlc.logical, third.hlc.logical],
      <int>[0, 1, 2],
    );
    expect(first.hlc.compareTo(second.hlc), lessThan(0));
    expect(second.hlc.compareTo(third.hlc), lessThan(0));

    final afterTick = appendAt(base.add(const Duration(milliseconds: 1)), 3);
    expect(afterTick.hlc.physical, base.millisecondsSinceEpoch + 1);
    expect(afterTick.hlc.logical, 0);
  });

  test('currentHlcWatermark returns the greatest HLC in the ledger', () {
    final base = DateTime.utc(2026, 2, 1, 8, 0, 0);
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: base,
    );
    final latest = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _movementPayload(1),
      now: base.add(const Duration(seconds: 1)),
    );

    final watermark = store.currentHlcWatermark();
    expect(watermark, isNotNull);
    expect(watermark!.compareTo(latest.hlc), 0);
  });

  test('eventsByHlc filters events after a watermark in HLC order', () {
    final base = DateTime.utc(2026, 2, 2, 9, 0, 0);
    final created = <LedgerEvent>[
      for (var index = 0; index < 5; index++)
        store.appendNew(
          storeId: 'store-1',
          deviceId: 'device-a',
          type: 'stock.moved',
          payload: _movementPayload(index),
          now: base.add(Duration(milliseconds: index)),
        ),
    ];

    final all = store.eventsByHlc();
    expect(
      all.map((event) => event.eventId),
      created.map((event) => event.eventId),
    );

    final tail = store.eventsByHlc(after: created[2].hlc);
    expect(
      tail.map((event) => event.eventId),
      created.skip(3).map((event) => event.eventId),
    );
  });

  test('eventsForDevice filters by seq', () {
    for (var index = 0; index < 4; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    expect(
      store.eventsForDevice('device-a', afterSeq: 2).map((event) => event.seq),
      <int>[3, 4],
    );
  });

  test('appendBatch with assignLocalReceivedAt rewrites received_at only', () {
    final occurredAt = DateTime.utc(2020, 1, 1);
    final events = <LedgerEvent>[
      LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'stock.moved',
        payload: _movementPayload(0),
        occurredAt: occurredAt,
        receivedAt: occurredAt,
      ),
    ];

    expect(store.appendBatch(events, assignLocalReceivedAt: true), 1);
    final stored = store.eventsAfter(<String, int>{}).single;
    expect(stored.occurredAt, occurredAt);
    expect(stored.receivedAt.isAfter(occurredAt), isTrue);
  });

  test('metadata round-trips', () {
    store.setMeta('device_id', 'device-a');
    store.setMeta('device_id', 'device-b');

    expect(store.meta('device_id'), 'device-b');
    expect(store.meta('missing'), isNull);
  });

  test('import batch records are idempotent and readable', () {
    expect(
      store.recordImportBatch(
        batchId: 'batch-1',
        source: 'manual-export',
        eventCount: 10,
        duplicateCount: 2,
        contentHash: 'sha256:abc',
      ),
      isTrue,
    );
    expect(
      store.recordImportBatch(
        batchId: 'batch-1',
        source: 'manual-export',
        eventCount: 10,
        duplicateCount: 2,
        contentHash: 'sha256:abc',
      ),
      isFalse,
    );

    final record = store.importBatch('batch-1');
    expect(record, isNotNull);
    expect(record!.eventCount, 10);
    expect(record.duplicateCount, 2);
    expect(record.contentHash, 'sha256:abc');
    expect(store.importBatches(), hasLength(1));
  });

  test('snapshots round-trip and latest follows the HLC watermark', () {
    final early = Hlc(physical: 1000, logical: 0, deviceId: 'device-a');
    final late = Hlc(physical: 2000, logical: 3, deviceId: 'device-b');

    expect(
      store.saveSnapshot(
        snapshotId: 'snapshot-early',
        projection: 'inventory',
        watermark: early,
        vector: <String, int>{'device-a': 10},
        schemaVersion: 1,
        contentHash: 'sha256:early',
        state: <String, Object?>{'stock': 1},
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      isTrue,
    );
    expect(
      store.saveSnapshot(
        snapshotId: 'snapshot-late',
        projection: 'inventory',
        watermark: late,
        vector: <String, int>{'device-a': 10, 'device-b': 2},
        schemaVersion: 1,
        contentHash: 'sha256:late',
        state: <String, Object?>{'stock': 2},
        createdAt: DateTime.utc(2026, 1, 2),
      ),
      isTrue,
    );

    final latest = store.latestSnapshot('inventory');
    expect(latest, isNotNull);
    expect(latest!.snapshotId, 'snapshot-late');
    expect(latest.watermark.compareTo(late), 0);
    expect(latest.vector, <String, int>{'device-a': 10, 'device-b': 2});
    expect(latest.state['stock'], 2);
    expect(store.latestSnapshot('missing'), isNull);
  });

  test('saveSnapshot 用同一 snapshot_id 重复保存时替换旧内容', () {
    final watermark = Hlc(physical: 1000, logical: 0, deviceId: 'device-a');

    expect(
      store.saveSnapshot(
        snapshotId: 'snapshot-1',
        projection: 'inventory',
        watermark: watermark,
        vector: <String, int>{'device-a': 1},
        schemaVersion: 1,
        contentHash: 'sha256:first',
        state: <String, Object?>{'stock': 1},
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      isTrue,
    );
    expect(
      store.saveSnapshot(
        snapshotId: 'snapshot-1',
        projection: 'inventory',
        watermark: watermark,
        vector: <String, int>{'device-a': 2},
        schemaVersion: 1,
        contentHash: 'sha256:second',
        state: <String, Object?>{'stock': 2},
        createdAt: DateTime.utc(2026, 1, 2),
      ),
      isTrue,
    );

    final latest = store.latestSnapshot('inventory');
    expect(latest, isNotNull);
    expect(latest!.contentHash, 'sha256:second');
    expect(latest.state['stock'], 2);
    expect(latest.vector, <String, int>{'device-a': 2});
  });

  test('migrations are repeatable and preserve existing data', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db);
    expect(db.userVersion, ledgerSchemaVersion);

    final directStore = SqliteEventStore(db);
    directStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    migrateLedgerDatabase(db);
    migrateLedgerDatabase(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(directStore.count(), 1);
  });

  test('v1 旧库升级到当前版本：整库重置为新基线，旧事件清空且幂等', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db, targetVersion: 1);
    expect(db.userVersion, 1);

    db.execute(
      '''
INSERT INTO events (
  event_id, store_id, device_id, seq, type, schema_version,
  hlc_physical, hlc_logical, occurred_at_ms, received_at_ms, payload_json
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        'legacy-event-1',
        'store-1',
        'device-a',
        1,
        'store.settings_updated',
        1,
        1000,
        0,
        1000,
        1000,
        jsonEncode(<String, Object?>{
          'key': 'legacy',
          'value': 1,
          'operator_id': 'raw',
        }),
      ],
    );

    migrateLedgerDatabase(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(db.select('SELECT COUNT(*) AS total FROM events').first['total'], 0);
    expect(
      db.select('SELECT COUNT(*) AS total FROM snapshots').first['total'],
      0,
    );
    expect(
      db
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((row) => row['name'] as String)
          .toSet(),
      contains('projection_stock_units'),
    );
    expect(() => migrateLedgerDatabase(db), returnsNormally);
    expect(db.userVersion, ledgerSchemaVersion);
  });

  test('v5 旧库升级到当前版本：无数据迁移，整库重置为新基线并幂等', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db, targetVersion: 5);
    db.execute('''
CREATE TABLE IF NOT EXISTS projection_stock_units (
  stock_unit_id TEXT NOT NULL PRIMARY KEY,
  barcode TEXT NOT NULL,
  unit TEXT NOT NULL,
  price_cents INTEGER NOT NULL,
  active INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  field_versions_json TEXT NOT NULL
) WITHOUT ROWID
''');
    db.execute(
      'INSERT INTO events (event_id, store_id, device_id, seq, type, '
      'schema_version, hlc_physical, hlc_logical, occurred_at_ms, '
      'received_at_ms, payload_json) VALUES '
      "('legacy-1', 'store-1', 'device-a', 1, 'stock.moved', 1, "
      "1000, 0, 1000, 1000, '{}')",
    );
    expect(
      () => db.execute(
        'CREATE INDEX IF NOT EXISTS idx_projection_stock_units_group '
        'ON projection_stock_units (group_id)',
      ),
      throwsA(isA<SqliteException>()),
    );

    final store = SqliteEventStore(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(ledgerSchemaVersion, 8);
    expect(store.count(), 0);
    expect(() => migrateLedgerDatabase(db), returnsNormally);
    expect(db.userVersion, ledgerSchemaVersion);

    final projectionStore = SqliteProjectionStore(store);
    expect(projectionStore.rebuild().appliedEventCount, 0);
    final columns = db
        .select('PRAGMA table_info(projection_stock_units)')
        .map((row) => row['name'] as String)
        .toSet();
    expect(columns, containsAll(<String>['name', 'category', 'group_id']));
  });

  test('v6 旧库升级到 v8：整库重置、旧事件清空、墓碑表建好且幂等', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db);
    final seeded = SqliteEventStore(db);
    seeded.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    seeded.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(1),
    );
    expect(seeded.count(), 2);

    db.execute('DROP TABLE IF EXISTS projection_stock_unit_deleted');
    db.execute(
      'DROP INDEX IF EXISTS idx_projection_stock_unit_deleted_barcode',
    );
    db.userVersion = 6;

    final store = SqliteEventStore(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(store.count(), 0);
    final tables = db
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name'] as String)
        .toSet();
    expect(tables, contains('projection_stock_unit_deleted'));
    expect(tables, isNot(contains('projection_products')));
    expect(() => migrateLedgerDatabase(db), returnsNormally);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(store.count(), 0);
  });

  test('eventsAfterJson forwards rows without schema validation', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db);
    final directStore = SqliteEventStore(db);

    final now = DateTime.now().toUtc();
    db.execute(
      '''
INSERT INTO events (
  event_id, store_id, device_id, seq, type, schema_version,
  hlc_physical, hlc_logical, occurred_at_ms, received_at_ms, payload_json
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        '01930000-0000-7000-8000-000000000099',
        'store-1',
        'device-a',
        1,
        'store.settings_updated',
        99,
        now.millisecondsSinceEpoch,
        0,
        now.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
        jsonEncode(<String, Object?>{
          'key': 'future',
          'value': true,
          'operator_id': 'raw',
        }),
      ],
    );

    final raw = directStore.eventsAfterJson(<String, int>{});
    expect(raw, hasLength(1));
    expect(raw.single['schema_version'], 99);
    expect(
      () => directStore.eventsAfter(<String, int>{}),
      throwsFormatException,
    );
  });

  test('接收远端高 HLC 后本地 appendNew 与重启后的时钟都不落后', () {
    final base = DateTime.utc(2026, 5, 1, 9);
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: base,
    );
    final remoteHlc = Hlc(
      physical: base.add(const Duration(seconds: 10)).millisecondsSinceEpoch,
      logical: 0,
      deviceId: 'device-b',
    );
    final remote = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-b',
      seq: 1,
      type: 'stock.moved',
      payload: _movementPayload(1),
      hlc: remoteHlc,
      occurredAt: base.add(const Duration(seconds: 10)),
    );
    store.appendBatch(<LedgerEvent>[remote]);

    final next = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(2),
      now: base.add(const Duration(milliseconds: 1)),
    );
    expect(next.hlc.compareTo(remoteHlc), greaterThan(0));
    expect(next.hlc.physical, greaterThanOrEqualTo(remoteHlc.physical));

    final reopened = SqliteEventStore(store.database);
    final afterRestart = reopened.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(3),
      now: base.add(const Duration(milliseconds: 2)),
    );
    expect(afterRestart.hlc.compareTo(next.hlc), greaterThan(0));
  });
}
