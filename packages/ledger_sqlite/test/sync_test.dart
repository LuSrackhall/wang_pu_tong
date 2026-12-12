import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late SqliteEventStore serverStore;
  late SqliteEventStore clientStore;
  late SpikeSyncServer server;

  setUp(() async {
    serverStore = SqliteEventStore(sqlite3.openInMemory())
      ..setMeta('device_id', 'server-device')
      ..setMeta('store_id', 'store-1');
    clientStore = SqliteEventStore(sqlite3.openInMemory())
      ..setMeta('device_id', 'client-device')
      ..setMeta('store_id', 'store-1');
    server = SpikeSyncServer(store: serverStore);
  });

  tearDown(() async {
    await server.stop();
    serverStore.close();
    clientStore.close();
  });

  test('1000 events sync from server to client over localhost', () async {
    for (var index = 0; index < 1000; index++) {
      serverStore.appendNew(
        storeId: 'store-1',
        deviceId: 'server-device',
        type: 'spike.bench',
        payload: <String, Object?>{'index': index},
      );
    }

    final port = await server.start(port: 0);
    final result = await SpikeSyncClient(
      store: clientStore,
    ).sync(host: '127.0.0.1', port: port, timeout: const Duration(seconds: 60));

    expect(result.received, 1000);
    expect(result.sent, 0);
    expect(clientStore.count(), 1000);
    expect(clientStore.currentVector(), <String, int>{'server-device': 1000});
    expect(result.duration, lessThan(const Duration(seconds: 10)));
    // ignore: avoid_print
    print(
      '1000-event sync: ${result.duration.inMilliseconds}ms '
      '(${result.eventsPerSecond.toStringAsFixed(0)} events/s)',
    );
  });

  test('two-way sync merges both event sets and is idempotent', () async {
    for (var index = 0; index < 40; index++) {
      serverStore.appendNew(
        storeId: 'store-1',
        deviceId: 'server-device',
        type: 'spike.scan',
        payload: <String, Object?>{'index': index},
      );
    }
    for (var index = 0; index < 7; index++) {
      clientStore.appendNew(
        storeId: 'store-1',
        deviceId: 'client-device',
        type: 'spike.scan',
        payload: <String, Object?>{'index': index},
      );
    }

    final port = await server.start(port: 0);
    final first = await SpikeSyncClient(
      store: clientStore,
    ).sync(host: '127.0.0.1', port: port);

    expect(first.received, 40);
    expect(first.sent, 7);
    expect(clientStore.count(), 47);
    expect(serverStore.count(), 47);

    final second = await SpikeSyncClient(
      store: clientStore,
    ).sync(host: '127.0.0.1', port: port);

    expect(second.received, 0);
    expect(second.sent, 0);
    expect(clientStore.count(), 47);
    expect(serverStore.count(), 47);
  });

  test('store mismatch is rejected before any events are exchanged', () async {
    serverStore.setMeta('store_id', 'other-store');
    final port = await server.start(port: 0);

    await expectLater(
      SpikeSyncClient(store: clientStore).sync(host: '127.0.0.1', port: port),
      throwsA(isA<SyncException>()),
    );
  });
}
