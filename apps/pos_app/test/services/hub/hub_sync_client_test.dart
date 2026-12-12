import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/hub/hub_sync_client.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';

import 'hub_sync_test_support.dart';

void main() {
  test('店主机断网时本地账本保留，恢复后补齐同步', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final int port = await reserveFreePort();
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
      displayName: '店主机',
    );
    final client = HubSyncClient(ledger: terminalLedger);

    appendTestEvents(terminalLedger, count: 2);
    await expectLater(client.syncHub(endpoint), throwsA(isA<SyncException>()));

    expect(terminalLedger.eventCount, 2);
    expect(client.statusFor(endpoint).consecutiveFailures, 1);
    expect(client.statusFor(endpoint).lastError, isNotNull);

    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    await server.start(port: port);

    final result = await client.syncHub(endpoint);

    expect(result.sent, 2);
    expect(hubLedger.eventCount, 2);
    expect(client.statusFor(endpoint).consecutiveFailures, 0);
    expect(client.statusFor(endpoint).lastError, isNull);
  });

  test('新终端从店主机获得全量历史，不依赖其他终端', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    appendTestEvents(hubLedger, count: 4);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);

    final replacement = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'replacement-1',
    );
    final client = HubSyncClient(ledger: replacement);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
    );

    final result = await client.syncHub(endpoint);

    expect(result.received, 4);
    expect(replacement.eventCount, 4);
    expect(result.complete, isTrue);
  });

  test('按保存的地址顺序回退连接店主机', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    appendTestEvents(hubLedger, count: 1);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);
    final int closedPort = await reserveFreePort();

    final terminal = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final client = HubSyncClient(ledger: terminal);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$closedPort', '127.0.0.1:$port'],
      deviceId: 'hub-1',
    );

    final result = await client.syncHub(endpoint);

    expect(result.received, 1);
    expect(terminal.eventCount, 1);
  });
}
