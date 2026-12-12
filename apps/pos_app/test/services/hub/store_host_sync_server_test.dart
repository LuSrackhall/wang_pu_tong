import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';
import 'package:pos_app/services/sync/websocket_sync_transport.dart';

import 'hub_sync_test_support.dart';

void main() {
  test('店主机通过 WebSocket 提供全量账本并接收终端事件', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    appendTestEvents(hubLedger, count: 3);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);

    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    appendTestEvents(terminalLedger, count: 2);

    final client = SyncClient(
      ledger: terminalLedger,
      timeout: const Duration(seconds: 5),
    );
    final channel = await const WebSocketSyncTransport().connect(
      SyncPeerAddress(host: '127.0.0.1', port: port),
    );
    final result = await client.sync(channel);

    expect(result.received, 3);
    expect(result.sent, 2);
    expect(result.snapshotApplied, isFalse);
    expect(terminalLedger.eventCount, 5);
    expect(hubLedger.eventCount, 5);
  });

  test('店铺身份通过普通 HTTP 请求返回', () async {
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final server = StoreHostSyncServer(ledger: ledger);
    addTearDown(server.stop);
    final int port = await server.start(port: 0);

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse('http://127.0.0.1:$port/'));
    final response = await request.close();
    final String body = await response.transform(utf8.decoder).join();
    final Map<String, Object?> payload = Map<String, Object?>.from(
      jsonDecode(body) as Map,
    );

    expect(response.statusCode, HttpStatus.ok);
    expect(payload['protocol'], 'wpt-hub-presence');
    expect(payload['version'], 1);
    expect(payload['store_id'], 'store-1');
    expect(payload['device_id'], 'hub-1');
    expect(payload['role'], StoreRole.storeHost.wireName);
    expect(payload['sync'], 'websocket');
  });

  test('停止后释放店主机端口', () async {
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final server = StoreHostSyncServer(ledger: ledger);
    final int port = await server.start(port: 0);

    await server.stop();

    expect(server.isRunning, isFalse);
    expect(server.actualPort, 0);
    final rebound = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(rebound.close);
  });
}
