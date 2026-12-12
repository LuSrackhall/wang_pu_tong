import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

import '../event_store.dart';
import 'sync_protocol.dart';

/// Raised when a spike sync session cannot complete.
class SpikeSyncException implements Exception {
  SpikeSyncException(this.message);

  final String message;

  @override
  String toString() => 'SpikeSyncException: $message';
}

/// WebSocket sync client used by the Phase 0 spike.
class SpikeSyncClient {
  SpikeSyncClient({required SqliteEventStore store, this.batchSize = 500})
    : _store = store;

  final SqliteEventStore _store;
  final int batchSize;

  Future<SpikeSyncResult> sync({
    required String host,
    int port = 8765,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final stopwatch = Stopwatch()..start();
    final socket = await WebSocket.connect(
      'ws://$host:$port',
    ).timeout(const Duration(seconds: 10));
    final channel = _JsonChannel(socket);
    try {
      socket.add(
        jsonEncode(
          SpikeSyncHello(
            storeId: _store.meta('store_id') ?? 'spike-store',
            deviceId: _store.meta('device_id') ?? 'client',
            vector: _store.currentVector(),
            hlcWatermark: _store.currentHlcWatermark(),
          ).toJson('hello'),
        ),
      );
      final serverHelloMessage = await channel.next(timeout: timeout);
      if (serverHelloMessage['type'] == 'error') {
        throw SpikeSyncException(
          'server rejected sync: ${serverHelloMessage['code']}: '
          '${serverHelloMessage['message']}',
        );
      }
      if (serverHelloMessage['type'] != 'hello') {
        throw SpikeSyncException(
          'expected hello, got ${serverHelloMessage['type']}',
        );
      }
      final serverHello = SpikeSyncHello.fromJson(serverHelloMessage);
      final localStoreId = _store.meta('store_id') ?? 'spike-store';
      if (serverHello.storeId != localStoreId) {
        throw SpikeSyncException(
          'store mismatch: local $localStoreId, remote ${serverHello.storeId}',
        );
      }

      var received = 0;
      pullLoop:
      while (true) {
        final message = await channel.next(timeout: timeout);
        switch (message['type']) {
          case 'events':
            final rawEvents = decodeEventJsonList(message);
            for (final raw in rawEvents) {
              final code = eventRejectionCodeForJson(
                raw,
                storeId: localStoreId,
              );
              if (code != null) {
                throw SpikeSyncException(
                  'rejected remote event ${raw['event_id']}: $code '
                  '(store ${raw['store_id']}, '
                  'schema ${raw['schema_version']})',
                );
              }
            }
            final List<LedgerEvent> events;
            try {
              events = rawEvents
                  .map(LedgerEvent.fromJson)
                  .toList(growable: false);
            } on FormatException catch (error) {
              throw SpikeSyncException('malformed remote event: $error');
            }
            received += _store.appendBatch(events, assignLocalReceivedAt: true);
          case 'events_done':
            break pullLoop;
          default:
            throw SpikeSyncException(
              'unexpected pull message ${message['type']}',
            );
        }
      }

      var sent = 0;
      final cursor = <String, int>{...serverHello.vector};
      while (true) {
        final events = _store.eventsAfter(cursor, limit: batchSize);
        if (events.isEmpty) {
          break;
        }
        socket.add(
          jsonEncode(encodeEventsMessage(events, type: 'push_events')),
        );
        for (final event in events) {
          final current = cursor[event.deviceId] ?? 0;
          if (event.seq > current) {
            cursor[event.deviceId] = event.seq;
          }
        }
        sent += events.length;
        if (events.length < batchSize) {
          break;
        }
      }
      socket.add(jsonEncode(<String, Object?>{'type': 'push_done'}));

      final ack = await channel.next(timeout: timeout);
      if (ack['type'] != 'ack') {
        throw SpikeSyncException('expected ack, got ${ack['type']}');
      }
      stopwatch.stop();
      return SpikeSyncResult(
        sent: sent,
        received: received,
        duplicates: (ack['duplicates'] as num?)?.toInt() ?? 0,
        duration: stopwatch.elapsed,
      );
    } finally {
      await channel.close();
    }
  }
}

/// Buffers JSON messages from a WebSocket so request/response style code can
/// await one message at a time.
class _JsonChannel {
  _JsonChannel(this._socket) {
    _subscription = _socket.listen(
      (dynamic raw) {
        if (raw is! String) {
          return;
        }
        _deliver(jsonDecode(raw) as Map<String, Object?>);
      },
      onError: (Object error, StackTrace stackTrace) => _fail(error),
      onDone: () => _fail(SpikeSyncException('connection closed by peer')),
    );
  }

  final WebSocket _socket;
  late final StreamSubscription<dynamic> _subscription;
  final List<Map<String, Object?>> _buffer = <Map<String, Object?>>[];
  final List<Completer<Map<String, Object?>>> _waiters =
      <Completer<Map<String, Object?>>>[];

  Future<Map<String, Object?>> next({required Duration timeout}) {
    if (_buffer.isNotEmpty) {
      return Future<Map<String, Object?>>.value(_buffer.removeAt(0));
    }
    final completer = Completer<Map<String, Object?>>();
    _waiters.add(completer);
    return completer.future.timeout(
      timeout,
      onTimeout: () =>
          throw SpikeSyncException('timed out waiting for sync message'),
    );
  }

  void _deliver(Map<String, Object?> message) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(message);
    } else {
      _buffer.add(message);
    }
  }

  void _fail(Object error) {
    for (final waiter in _waiters) {
      if (!waiter.isCompleted) {
        waiter.completeError(error);
      }
    }
    _waiters.clear();
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _socket.close();
  }
}
