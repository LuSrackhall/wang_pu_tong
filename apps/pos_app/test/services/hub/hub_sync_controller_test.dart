import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_local_store.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/settings/application/store_role_controller.dart';
import 'package:pos_app/features/settings/data/store_config_local_store.dart';
import 'package:pos_app/features/settings/data/store_config_repository.dart';
import 'package:pos_app/features/settings/data/store_host_presence_server.dart';
import 'package:pos_app/services/hub/hub_sync_coordinator.dart';
import 'package:pos_app/services/hub/hub_sync_providers.dart';

void main() {
  test('启动时按店铺配置启用店主机同步服务', () async {
    final localStore = _MemoryStoreConfigLocalStore();
    final repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'hub-1',
    );
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final pairingRepository = PairingRepository(
      localStore: _MemoryPairingLocalStore(),
      storeId: 'store-1',
      ledgerDeviceId: 'hub-1',
      defaultDisplayName: 'hub',
    );
    final container = ProviderContainer(
      overrides: [
        storeConfigRepositoryProvider.overrideWith(
          (Ref ref) async => repository,
        ),
        pairingRepositoryProvider.overrideWith(
          (Ref ref) async => pairingRepository,
        ),
        hubSyncLedgerProvider.overrideWith((Ref ref) async => ledger),
        hubSyncClientLedgerProvider.overrideWith((Ref ref) async => ledger),
        hubSyncServerPortProvider.overrideWithValue(0),
        storeHostPresenceServerProvider.overrideWithValue(
          _FakeStoreHostPresenceServer(),
        ),
      ],
    );
    addTearDown(container.dispose);

    final initial = await container.read(hubSyncControllerProvider.future);
    expect(initial.mode, HubSyncMode.inactive);

    await repository.save(
      StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'hub-1',
      ).enableStoreHost(),
    );
    await _waitUntil(
      () =>
          container.read(hubSyncControllerProvider).value?.serverRunning ??
          false,
    );

    final updated = container.read(hubSyncControllerProvider).value!;
    expect(updated.mode, HubSyncMode.storeHost);
    expect(updated.serverPort, greaterThan(0));
  });

  test('切换为店主机档终端后停止服务端并进入终端模式', () async {
    final localStore = _MemoryStoreConfigLocalStore();
    final repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'hub-1',
    );
    final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final pairingRepository = PairingRepository(
      localStore: _MemoryPairingLocalStore(),
      storeId: 'store-1',
      ledgerDeviceId: 'hub-1',
      defaultDisplayName: 'hub',
    );
    final container = ProviderContainer(
      overrides: [
        storeConfigRepositoryProvider.overrideWith(
          (Ref ref) async => repository,
        ),
        pairingRepositoryProvider.overrideWith(
          (Ref ref) async => pairingRepository,
        ),
        hubSyncLedgerProvider.overrideWith((Ref ref) async => ledger),
        hubSyncClientLedgerProvider.overrideWith((Ref ref) async => ledger),
        hubSyncServerPortProvider.overrideWithValue(0),
        storeHostPresenceServerProvider.overrideWithValue(
          _FakeStoreHostPresenceServer(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(hubSyncControllerProvider.future);
    await repository.save(
      StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'hub-1',
      ).enableStoreHost(),
    );
    await _waitUntil(
      () =>
          container.read(hubSyncControllerProvider).value?.serverRunning ??
          false,
    );

    await repository.save(
      StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'hub-1',
      ).withTopology(StoreTopology.hub),
    );
    await _waitUntil(
      () =>
          container.read(hubSyncControllerProvider).value?.mode ==
          HubSyncMode.terminal,
    );

    final updated = container.read(hubSyncControllerProvider).value!;
    expect(updated.serverRunning, isFalse);
  });
}

Future<void> _waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待状态更新超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _MemoryStoreConfigLocalStore implements StoreConfigLocalStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String value) async {
    content = value;
  }
}

class _MemoryPairingLocalStore implements PairingLocalStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String value) async {
    content = value;
  }
}

class _FakeStoreHostPresenceServer implements StoreHostPresenceServer {
  @override
  bool get isRunning => false;

  @override
  int get port => 0;

  @override
  Future<void> start({
    required StoreConfig config,
    int port = ManualPeerAddress.defaultPort,
  }) async {}

  @override
  Future<void> stop() async {}
}
