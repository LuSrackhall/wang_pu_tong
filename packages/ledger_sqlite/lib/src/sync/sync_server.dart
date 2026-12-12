import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../event.dart';
import '../event_store.dart';
import 'sync_protocol.dart';

/// Minimal WebSocket sync server for the Phase 0 two-device spike.
///
/// Protocol (JSON text frames):
/// 1. client sends `hello` with its version vector;
/// 2. server replies `hello` and streams every event the client is missing
///    as `events` batches, ending with `events_done`;
/// 3. client pushes its own missing events as `push_events` batches, then
///    `push_done`;
/// 4. server answers `ack` with accepted/duplicate counts.
class SpikeSyncServer {
  SpikeSyncServer({required SqliteEventStore store, this.batchSize = 500})
    : _store = store;

  final SqliteEventStore _store;
  final int batchSize;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;

  bool get isRunning => _server != null;

  int get port => _server?.port ?? 0;

  Future<int> start({int port = 8765}) async {
    if (_server != null) {
      return _server!.port;
    }
    _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _subscription = _server!.listen(_handleRequest);
    return _server!.port;
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _server?.close(force: true);
    _server = null;
  }

  /// IPv4 addresses the peer can try when mDNS is unavailable.
  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return <String>[
      for (final interface in interfaces)
        for (final address in interface.addresses) address.address,
    ];
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    await _handleSocket(socket);
  }

  Future<void> _handleSocket(WebSocket socket) async {
    var pushedAccepted = 0;
    var pushedDuplicates = 0;
    final localStoreId = _store.meta('store_id') ?? '';
    try {
      await for (final raw in socket) {
        if (raw is! String) {
          continue;
        }
        final message = jsonDecode(raw) as Map<String, Object?>;
        switch (message['type']) {
          case 'hello':
            final hello = SpikeSyncHello.fromJson(message);
            if (hello.storeId != localStoreId) {
              socket.add(
                jsonEncode(<String, Object?>{
                  'type': 'error',
                  'code': 'store_mismatch',
                  'message':
                      'store mismatch: expected $localStoreId, '
                      'received ${hello.storeId}',
                  'expected_store_id': localStoreId,
                  'received_store_id': hello.storeId,
                }),
              );
              await socket.close();
              return;
            }
            socket.add(
              jsonEncode(
                SpikeSyncHello(
                  storeId: localStoreId,
                  deviceId: _store.meta('device_id') ?? 'server',
                  vector: _store.currentVector(),
                  hlcWatermark: _store.currentHlcWatermark(),
                ).toJson('hello'),
              ),
            );
            var sent = 0;
            final cursor = <String, int>{...hello.vector};
            while (true) {
              final events = _store.eventsAfterJson(cursor, limit: batchSize);
              if (events.isEmpty) {
                break;
              }
              socket.add(jsonEncode(encodeEventJsonMessage(events)));
              for (final event in events) {
                final deviceId = event['device_id'] as String;
                final seq = event['seq'] as int;
                final current = cursor[deviceId] ?? 0;
                if (seq > current) {
                  cursor[deviceId] = seq;
                }
              }
              sent += events.length;
              if (events.length < batchSize) {
                break;
              }
            }
            socket.add(
              jsonEncode(<String, Object?>{
                'type': 'events_done',
                'count': sent,
              }),
            );
          case 'push_events':
            final rawEvents = decodeEventJsonList(message);
            for (final raw in rawEvents) {
              final code = eventRejectionCodeForJson(
                raw,
                storeId: localStoreId,
              );
              if (code != null) {
                final reason = code == 'foreign_store'
                    ? 'event ${raw['event_id']} belongs to store '
                          '${raw['store_id']}, expected $localStoreId'
                    : 'event ${raw['event_id']} uses unsupported schema '
                          'version ${raw['schema_version']} '
                          '(supported: $supportedEventSchemaVersion)';
                socket.add(
                  jsonEncode(<String, Object?>{
                    'type': 'error',
                    'code': code,
                    'event_id': raw['event_id'],
                    'message': reason,
                  }),
                );
                await socket.close();
                return;
              }
            }
            final List<LedgerEvent> events;
            try {
              events = rawEvents
                  .map(LedgerEvent.fromJson)
                  .toList(growable: false);
            } on FormatException catch (error) {
              socket.add(
                jsonEncode(<String, Object?>{
                  'type': 'error',
                  'code': 'malformed_event',
                  'message': 'malformed event: $error',
                }),
              );
              await socket.close();
              return;
            }
            final inserted = _store.appendBatch(
              events,
              assignLocalReceivedAt: true,
            );
            pushedAccepted += inserted;
            pushedDuplicates += events.length - inserted;
          case 'push_done':
            socket.add(
              jsonEncode(<String, Object?>{
                'type': 'ack',
                'accepted': pushedAccepted,
                'duplicates': pushedDuplicates,
              }),
            );
          case 'bye':
            await socket.close();
            return;
        }
      }
    } catch (error) {
      try {
        await socket.close(
          WebSocketStatus.internalServerError,
          'sync error: $error',
        );
      } on Object {
        // The peer may already be gone; nothing else to do.
      }
    }
  }
}
