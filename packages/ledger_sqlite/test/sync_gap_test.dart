import 'dart:io';

import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  group('SqliteEventStore seq 缺口', () {
    late Database db;
    late SqliteEventStore store;

    setUp(() {
      db = openInMemoryLedgerDatabase();
      store = SqliteEventStore(db);
    });

    tearDown(() {
      db.dispose();
    });

    test('迁移创建流状态表并从既有事件重建缺口', () {
      final rows = db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('sync_streams', 'sync_gaps') ORDER BY name",
      );
      expect(rows.map((row) => row['name']), <String>[
        'sync_gaps',
        'sync_streams',
      ]);

      store.appendBatch(_events('device-a', 100, 200));
      expect(store.contiguousVector()['device-a'], 0);
      expect(store.gapRanges()['device-a'], <SyncSeqGap>[
        const SyncSeqGap(deviceId: 'device-a', startSeq: 1, endSeq: 99),
      ]);
      final fetched = store.eventsInRanges(<String, List<SyncSeqGap>>{
        'device-a': <SyncSeqGap>[
          const SyncSeqGap(deviceId: 'device-a', startSeq: 101, endSeq: 150),
        ],
      });
      expect(fetched, hasLength(50));
      expect(fetched.first.seq, 101);
      expect(fetched.last.seq, 150);
    });

    test('appendBatch 缺口记录与低段回填', () {
      store.appendBatch(_events('device-a', 151, 200));
      expect(store.contiguousVector()['device-a'], 0);
      expect(store.gapRangesForDevice('device-a'), hasLength(1));

      store.appendBatch(_events('device-a', 1, 150));
      expect(store.contiguousVector()['device-a'], 200);
      expect(store.gapRanges(), isEmpty);
    });

    test('重启后缺口状态保持', () {
      final dir = Directory.systemTemp.createTempSync('wpt-sync-gap-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/ledger.db';

      var fileDb = sqlite3.open(path);
      var fileStore = SqliteEventStore(fileDb);
      fileStore.appendBatch(_events('device-a', 100, 200));
      expect(fileStore.gapRangesForDevice('device-a'), hasLength(1));
      fileDb.dispose();

      fileDb = sqlite3.open(path);
      fileStore = SqliteEventStore(fileDb);
      addTearDown(fileDb.dispose);
      expect(fileStore.contiguousVector()['device-a'], 0);
      expect(fileStore.gapRanges()['device-a'], <SyncSeqGap>[
        const SyncSeqGap(deviceId: 'device-a', startSeq: 1, endSeq: 99),
      ]);
    });
  });
}

List<LedgerEvent> _events(String deviceId, int fromSeq, int toSeq) {
  return <LedgerEvent>[
    for (var seq = fromSeq; seq <= toSeq; seq++)
      LedgerEvent.create(
        storeId: 'store-1',
        deviceId: deviceId,
        seq: seq,
        type: 'stock.moved',
        payload: <String, Object?>{
          'movement_id': 'm-$deviceId-$seq',
          'stock_unit_id': 'p1',
          'direction': 'in',
          'qty': 1,
          'reason': 'test',
          'reference': '',
        },
        hlc: Hlc(physical: seq, logical: 0, deviceId: deviceId),
        occurredAt: DateTime.utc(2026, 1, 1).add(Duration(seconds: seq)),
      ),
  ];
}
