import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/hub/hub_sync_client.dart';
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

  test('不完整同步不更新 lastSyncedAt 并记录错误', () async {
    final terminal = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final pair = _TestChannelPair();
    final serverFuture = _fakeIncompleteServer(pair.server);
    final client = HubSyncClient(
      ledger: terminal,
      connector: (SyncPeerAddress address) async => pair.client,
    );
    final coordinator = HubSyncCoordinator(
      ledger: terminal,
      client: client,
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
    );
    addTearDown(coordinator.dispose);
    final config = StoreConfig(
      storeId: 'store-1',
      deviceId: 'terminal-1',
      topology: StoreTopology.hub,
      role: StoreRole.terminal,
      hub: StoreHubEndpoint(addresses: <String>['127.0.0.1:1']),
    );

    await coordinator.applyConfig(config);
    await serverFuture;

    expect(coordinator.status.lastSyncedAt, isNull);
    expect(coordinator.status.lastError, contains('incomplete'));
  });
}

Future<void> _fakeIncompleteServer(SyncMessageChannel channel) async {
  final helloMessage = await channel.receive(
    timeout: const Duration(seconds: 5),
  );
  final hello = SyncHello.fromJson(helloMessage);
  await channel.send(
    SyncHello(
      sessionId: hello.sessionId,
      storeId: 'store-1',
      deviceId: 'hub-1',
      vector: const <String, int>{'hub-1': 5},
      contiguousVector: const <String, int>{'hub-1': 5},
    ).toJson(),
  );
  await channel.send(<String, Object?>{
    'type': SyncMessageType.eventsDone,
    'session_id': hello.sessionId,
    'batch_count': 0,
    'event_count': 0,
  });
  while (true) {
    final message = await channel.receive(timeout: const Duration(seconds: 5));
    if (message['type'] == SyncMessageType.pushDone) {
      break;
    }
  }
  await channel.send(
    SyncAck(
      sessionId: hello.sessionId,
      vector: const <String, int>{},
      accepted: 0,
      duplicates: 0,
      rejected: const <SyncRejectedEvent>[],
    ).toJson(),
  );
}

final class _TestChannelPair {
  _TestChannelPair() {
    client = _TestChannel();
    server = _TestChannel();
    client.peer = server;
    server.peer = client;
  }

  late final _TestChannel client;
  late final _TestChannel server;
}

final class _TestChannel implements SyncMessageChannel {
  _TestChannel? peer;
  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  Completer<void>? _signal;
  bool _closed = false;

  @override
  Future<void> send(Map<String, Object?> message) async {
    final target = peer;
    if (_closed || target == null) {
      throw const SyncException(
        SyncErrorCode.transportClosed,
        'channel closed',
      );
    }
    target._inbox.add(Map<String, Object?>.from(message));
    target._wake();
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    while (_inbox.isEmpty) {
      if (_closed) {
        throw const SyncException(
          SyncErrorCode.transportClosed,
          'channel closed',
        );
      }
      final signal = _signal ??= Completer<void>();
      await signal.future;
    }
    return _inbox.removeAt(0);
  }

  void _wake() {
    final signal = _signal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
    _signal = null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _wake();
    final target = peer;
    if (target != null && !target._closed) {
      target._closed = true;
      target._wake();
    }
  }
}
