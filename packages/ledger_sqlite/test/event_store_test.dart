import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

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
      type: 'spike.scan',
      payload: <String, Object?>{'barcode': '6901234567890'},
    );
    final second = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'spike.scan',
      payload: <String, Object?>{'barcode': '6901234567891'},
    );
    final otherDevice = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-b',
      type: 'spike.scan',
      payload: <String, Object?>{'barcode': '6901234567892'},
    );

    expect(first.seq, 1);
    expect(second.seq, 2);
    expect(otherDevice.seq, 1);
    expect(store.currentVector(), <String, int>{'device-a': 2, 'device-b': 1});
  });

  test('duplicate event ids are ignored idempotently', () {
    const eventId = '01930000-0000-7000-8000-000000000001';
    final event = StoredEvent.create(
      eventId: eventId,
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: 1,
      type: 'spike.scan',
      payload: <String, Object?>{'barcode': '6901234567890'},
    );

    expect(store.append(event).inserted, isTrue);
    expect(store.append(event).inserted, isFalse);
    expect(store.count(), 1);
  });

  test('device sequence numbers are unique', () {
    final first = store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'spike.scan',
      payload: const <String, Object?>{},
    );
    final conflicting = StoredEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: first.seq,
      type: 'spike.scan',
      payload: const <String, Object?>{},
    );

    expect(() => store.append(conflicting), throwsA(isA<SqliteException>()));
  });

  test('eventsAfter returns only events beyond the version vector', () {
    for (var index = 0; index < 5; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'spike.bench',
        payload: <String, Object?>{'index': index},
      );
    }
    for (var index = 0; index < 3; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-b',
        type: 'spike.bench',
        payload: <String, Object?>{'index': index},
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

  test('batch append is transactional and reports inserted rows', () {
    final events = <StoredEvent>[
      for (var index = 0; index < 50; index++)
        StoredEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: index + 1,
          type: 'spike.bench',
          payload: <String, Object?>{'index': index},
        ),
    ];

    expect(store.appendBatch(events), 50);
    expect(store.appendBatch(events), 0);
    expect(store.count(), 50);
  });

  test('appendNew keeps HLC strictly increasing within one millisecond', () {
    final base = DateTime.utc(2026, 1, 1, 12, 0, 0, 500);
    StoredEvent appendAt(DateTime now, String barcode) => store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'spike.scan',
      payload: <String, Object?>{'barcode': barcode},
      now: now,
    );

    final first = appendAt(base, 'barcode-a');
    final second = appendAt(base, 'barcode-b');
    final third = appendAt(base, 'barcode-c');

    expect(first.hlc.physical, base.millisecondsSinceEpoch);
    expect(second.hlc.physical, base.millisecondsSinceEpoch);
    expect(third.hlc.physical, base.millisecondsSinceEpoch);
    expect(
      <int>[first.hlc.logical, second.hlc.logical, third.hlc.logical],
      <int>[0, 1, 2],
    );
    expect(first.hlc.compareTo(second.hlc), lessThan(0));
    expect(second.hlc.compareTo(third.hlc), lessThan(0));

    final afterTick = appendAt(
      base.add(const Duration(milliseconds: 1)),
      'barcode-d',
    );
    expect(afterTick.hlc.physical, base.millisecondsSinceEpoch + 1);
    expect(afterTick.hlc.logical, 0);
  });

  test('metadata round-trips', () {
    store.setMeta('device_id', 'device-a');
    store.setMeta('device_id', 'device-b');

    expect(store.meta('device_id'), 'device-b');
    expect(store.meta('missing'), isNull);
  });
}
