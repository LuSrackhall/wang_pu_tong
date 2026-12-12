import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/hub/hub_sync_coordinator.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';

import 'hub_sync_test_support.dart';

void main() {
  test('店主机配置启动同步服务端，退出店主机档后停止', () async {
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final coordinator = HubSyncCoordinator(
      ledger: ledger,
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
    );
    addTearDown(coordinator.dispose);
    final config = StoreConfig.initial(
      storeId: 'store-1',
      deviceId: 'hub-1',
    ).enableStoreHost();

    await coordinator.applyConfig(config);

    expect(coordinator.status.mode, HubSyncMode.storeHost);
    expect(coordinator.status.serverRunning, isTrue);
    expect(coordinator.status.serverPort, greaterThan(0));

    await coordinator.applyConfig(
      config.withTopology(StoreTopology.standalone),
    );

    expect(coordinator.status.mode, HubSyncMode.inactive);
    expect(coordinator.status.serverRunning, isFalse);
    expect(coordinator.status.serverPort, 0);
  });

  test('终端断网时本地收银不受影响，店主机恢复后自动补齐', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final int port = await reserveFreePort();
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    final coordinator = HubSyncCoordinator(
      ledger: terminalLedger,
      server: server,
      serverPort: port,
      syncInterval: const Duration(hours: 1),
    );
    addTearDown(coordinator.dispose);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
    );
    final config = StoreConfig(
      storeId: 'store-1',
      deviceId: 'terminal-1',
      topology: StoreTopology.hub,
      role: StoreRole.terminal,
      hub: endpoint,
    );

    appendTestEvents(terminalLedger, count: 2);
    await coordinator.applyConfig(config);

    expect(coordinator.status.mode, HubSyncMode.terminal);
    expect(coordinator.status.lastError, isNotNull);
    expect(terminalLedger.eventCount, 2);

    addTearDown(server.stop);
    await server.start(port: port);
    final result = await coordinator.syncNow();

    expect(result, isNotNull);
    expect(result!.sent, 2);
    expect(hubLedger.eventCount, 2);
    expect(coordinator.status.lastError, isNull);
    expect(coordinator.status.lastSyncedAt, isNotNull);
    expect(coordinator.status.peerStatus?.consecutiveFailures, 0);
  });

  test('非店主机档不启动监听也不发起同步', () async {
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-1');
    final coordinator = HubSyncCoordinator(
      ledger: ledger,
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
    );
    addTearDown(coordinator.dispose);
    final config = StoreConfig(
      storeId: 'store-1',
      deviceId: 'device-1',
      topology: StoreTopology.peer,
    );

    await coordinator.applyConfig(config);

    expect(coordinator.status.mode, HubSyncMode.inactive);
    expect(coordinator.status.serverRunning, isFalse);
    expect(await coordinator.syncNow(), isNull);
  });

  test('店主机档终端未配置店主机时保持待命', () async {
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'terminal-1');
    final coordinator = HubSyncCoordinator(
      ledger: ledger,
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
    );
    addTearDown(coordinator.dispose);
    final config = StoreConfig(
      storeId: 'store-1',
      deviceId: 'terminal-1',
      topology: StoreTopology.hub,
    );

    await coordinator.applyConfig(config);

    expect(coordinator.status.mode, HubSyncMode.terminal);
    expect(coordinator.status.serverRunning, isFalse);
    expect(await coordinator.syncNow(), isNull);
  });
}
