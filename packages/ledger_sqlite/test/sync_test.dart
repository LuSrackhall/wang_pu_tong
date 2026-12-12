import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _settingsPayload(String key, Object? value) {
  return <String, Object?>{'key': key, 'value': value, 'operator_id': 'spike'};
}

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
        type: 'store.settings_updated',
        payload: _settingsPayload('spike.bench', <String, Object?>{
          'index': index,
        }),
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
        type: 'store.settings_updated',
        payload: _settingsPayload('spike.scan', <String, Object?>{
          'index': index,
        }),
      );
    }
    for (var index = 0; index < 7; index++) {
      clientStore.appendNew(
        storeId: 'store-1',
        deviceId: 'client-device',
        type: 'store.settings_updated',
        payload: _settingsPayload('spike.scan', <String, Object?>{
          'index': index,
        }),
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
      throwsA(isA<SpikeSyncException>()),
    );
  });

  test('server rejects foreign-store hello without sending events', () async {
    final port = await server.start(port: 0);
    final raw = await _RawSyncClient.connect(port);
    addTearDown(raw.close);

    raw.send(
      SpikeSyncHello(
        storeId: 'other-store',
        deviceId: 'raw-client',
        vector: const <String, int>{},
      ).toJson('hello'),
    );

    final messages = await raw.collectUntilClosed();
    expect(messages, isNotEmpty);
    final error = messages.first;
    expect(error['type'], 'error');
    expect(error['code'], 'store_mismatch');
    expect(error['expected_store_id'], 'store-1');
    expect(error['received_store_id'], 'other-store');
    expect(messages.where((message) => message['type'] == 'events'), isEmpty);
  });

  test('server rejects foreign-store push without writing', () async {
    final port = await server.start(port: 0);
    final raw = await _RawSyncClient.connect(port);
    addTearDown(raw.close);
    await _handshake(raw);

    final foreign = LedgerEvent.create(
      storeId: 'other-store',
      deviceId: 'raw-client',
      seq: 1,
      type: 'store.settings_updated',
      payload: _settingsPayload('spike.scan', <String, Object?>{
        'barcode': 'foreign',
      }),
    );
    raw.send(encodeEventsMessage(<LedgerEvent>[foreign], type: 'push_events'));

    final error = await raw.next();
    expect(error['type'], 'error');
    expect(error['code'], 'foreign_store');
    expect(error['event_id'], foreign.eventId);
    expect(serverStore.count(), 0);
  });

  test(
    'server rejects unsupported schema version push without writing',
    () async {
      final port = await server.start(port: 0);
      final raw = await _RawSyncClient.connect(port);
      addTearDown(raw.close);
      await _handshake(raw);

      final futureEvent = _rawEventJson(
        storeId: 'store-1',
        deviceId: 'raw-client',
        seq: 1,
        schemaVersion: supportedEventSchemaVersion + 1,
      );
      raw.send(<String, Object?>{
        'type': 'push_events',
        'events': <Map<String, Object?>>[futureEvent],
      });

      final error = await raw.next();
      expect(error['type'], 'error');
      expect(error['code'], 'unsupported_schema_version');
      expect(error['event_id'], futureEvent['event_id']);
      expect(serverStore.count(), 0);
    },
  );

  test('client rejects foreign-store events pulled from server', () async {
    serverStore.append(
      LedgerEvent.create(
        storeId: 'other-store',
        deviceId: 'server-device',
        seq: 1,
        type: 'store.settings_updated',
        payload: _settingsPayload('spike.scan', <String, Object?>{
          'barcode': 'foreign',
        }),
      ),
    );
    final port = await server.start(port: 0);

    await expectLater(
      SpikeSyncClient(store: clientStore).sync(host: '127.0.0.1', port: port),
      throwsA(isA<SpikeSyncException>()),
    );
    expect(clientStore.count(), 0);
  });

  test(
    'client rejects unsupported schema version events pulled from server',
    () async {
      _insertRawEvent(
        serverStore.database,
        _rawEventJson(
          storeId: 'store-1',
          deviceId: 'server-device',
          seq: 1,
          schemaVersion: supportedEventSchemaVersion + 1,
        ),
      );
      final port = await server.start(port: 0);

      await expectLater(
        SpikeSyncClient(store: clientStore).sync(host: '127.0.0.1', port: port),
        throwsA(isA<SpikeSyncException>()),
      );
      expect(clientStore.count(), 0);
    },
  );

  test(
    'received events use local received_at and keep origin occurred_at',
    () async {
      final originals = <LedgerEvent>[
        for (var index = 0; index < 5; index++)
          serverStore.appendNew(
            storeId: 'store-1',
            deviceId: 'server-device',
            type: 'store.settings_updated',
            payload: _settingsPayload('spike.scan', <String, Object?>{
              'index': index,
            }),
          ),
      ];
      final before = DateTime.now().toUtc();
      final port = await server.start(port: 0);
      final result = await SpikeSyncClient(
        store: clientStore,
      ).sync(host: '127.0.0.1', port: port);
      final after = DateTime.now().toUtc();

      expect(result.received, originals.length);
      final receivedById = <String, LedgerEvent>{
        for (final event in clientStore.latest(limit: 10)) event.eventId: event,
      };
      for (final original in originals) {
        final event = receivedById[original.eventId];
        expect(event, isNotNull);
        expect(
          event!.receivedAt.isBefore(
            before.subtract(const Duration(seconds: 1)),
          ),
          isFalse,
        );
        expect(
          event.receivedAt.isAfter(after.add(const Duration(seconds: 1))),
          isFalse,
        );
        expect(
          event.occurredAt.millisecondsSinceEpoch,
          original.occurredAt.millisecondsSinceEpoch,
        );
      }
    },
  );
}

Map<String, Object?> _rawEventJson({
  required String storeId,
  required String deviceId,
  required int seq,
  required int schemaVersion,
}) {
  final now = DateTime.now().toUtc();
  return <String, Object?>{
    'event_id': newEventId(),
    'store_id': storeId,
    'device_id': deviceId,
    'seq': seq,
    'type': 'store.settings_updated',
    'schema_version': schemaVersion,
    'hlc': <String, Object?>{
      'physical': now.millisecondsSinceEpoch,
      'logical': 0,
      'device_id': deviceId,
    },
    'occurred_at': now.toIso8601String(),
    'received_at': now.toIso8601String(),
    'payload': _settingsPayload('spike.future', true),
  };
}

void _insertRawEvent(Database db, Map<String, Object?> event) {
  final hlc = event['hlc']! as Map<String, Object?>;
  db.execute(
    '''
INSERT INTO events (
  event_id, store_id, device_id, seq, type, schema_version,
  hlc_physical, hlc_logical, occurred_at_ms, received_at_ms, payload_json
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
    <Object?>[
      event['event_id'],
      event['store_id'],
      event['device_id'],
      event['seq'],
      event['type'],
      event['schema_version'],
      hlc['physical'],
      hlc['logical'],
      DateTime.parse(event['occurred_at']! as String).millisecondsSinceEpoch,
      DateTime.parse(event['received_at']! as String).millisecondsSinceEpoch,
      jsonEncode(event['payload']),
    ],
  );
}

/// Minimal raw WebSocket client used to bypass `SpikeSyncClient` validation.
class _RawSyncClient {
  _RawSyncClient(this._socket) {
    _subscription = _socket.listen(
      (dynamic raw) {
        if (raw is! String) {
          return;
        }
        final message = jsonDecode(raw) as Map<String, Object?>;
        if (_waiters.isNotEmpty) {
          _waiters.removeAt(0).complete(message);
        } else {
          _buffer.add(message);
        }
      },
      onError: (Object error) {
        for (final waiter in _waiters) {
          if (!waiter.isCompleted) {
            waiter.completeError(error);
          }
        }
        _waiters.clear();
        _completeDone();
      },
      onDone: _completeDone,
    );
  }

  static Future<_RawSyncClient> connect(int port) async {
    final socket = await WebSocket.connect('ws://127.0.0.1:$port');
    return _RawSyncClient(socket);
  }

  final WebSocket _socket;
  late final StreamSubscription<dynamic> _subscription;
  final List<Map<String, Object?>> _buffer = <Map<String, Object?>>[];
  final List<Completer<Map<String, Object?>>> _waiters =
      <Completer<Map<String, Object?>>>[];
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  void send(Map<String, Object?> message) => _socket.add(jsonEncode(message));

  Future<Map<String, Object?>> next({
    Duration timeout = const Duration(seconds: 5),
  }) {
    if (_buffer.isNotEmpty) {
      return Future<Map<String, Object?>>.value(_buffer.removeAt(0));
    }
    if (_closed) {
      return Future<Map<String, Object?>>.error(
        StateError('connection closed'),
      );
    }
    final completer = Completer<Map<String, Object?>>();
    _waiters.add(completer);
    return completer.future.timeout(timeout);
  }

  Future<List<Map<String, Object?>>> collectUntilClosed({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await _done.future.timeout(timeout);
    return List<Map<String, Object?>>.of(_buffer);
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _socket.close();
  }

  void _completeDone() {
    _closed = true;
    for (final waiter in _waiters) {
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('connection closed'));
      }
    }
    _waiters.clear();
    if (!_done.isCompleted) {
      _done.complete();
    }
  }
}

/// Completes the hello handshake and consumes the empty events stream.
Future<void> _handshake(_RawSyncClient raw) async {
  raw.send(
    SpikeSyncHello(
      storeId: 'store-1',
      deviceId: 'raw-client',
      vector: const <String, int>{},
    ).toJson('hello'),
  );
  final hello = await raw.next();
  expect(hello['type'], 'hello');
  final done = await raw.next();
  expect(done['type'], 'events_done');
}
