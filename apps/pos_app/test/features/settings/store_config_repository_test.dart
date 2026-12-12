import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/settings/data/store_config_repository.dart';

import 'store_role_test_support.dart';

void main() {
  test('首次加载生成单机档配置并落盘', () async {
    final InMemoryStoreConfigLocalStore localStore =
        InMemoryStoreConfigLocalStore();
    final StoreConfigRepository repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-a',
      clock: () => DateTime.utc(2026, 12, 13, 3, 0, 0),
    );

    final StoreConfig config = await repository.load();

    expect(config.storeId, 'store-1');
    expect(config.deviceId, 'device-a');
    expect(config.topology, StoreTopology.standalone);
    expect(config.role, StoreRole.terminal);
    expect(localStore.content, isNotNull);
    expect(localStore.writeCount, 1);

    final StoreConfig reloaded = await repository.load();
    expect(reloaded.toJson(), config.toJson());
    expect(localStore.writeCount, 1);
  });

  test('店主机角色配置可持久化并恢复', () async {
    final InMemoryStoreConfigLocalStore localStore =
        InMemoryStoreConfigLocalStore();
    final StoreConfigRepository repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-a',
    );

    final StoreConfig initial = await repository.load();
    await repository.save(initial.enableStoreHost());

    final StoreConfig reloaded = await repository.load();
    expect(reloaded.topology, StoreTopology.hub);
    expect(reloaded.role, StoreRole.storeHost);
    expect(reloaded.isStoreHost, isTrue);
  });

  test('终端连接店主机信息可持久化并恢复', () async {
    final InMemoryStoreConfigLocalStore localStore =
        InMemoryStoreConfigLocalStore();
    final StoreConfigRepository repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-a',
    );

    final StoreConfig initial = await repository.load();
    await repository.save(
      initial.enableHubTerminal(
        hub: StoreHubEndpoint(
          addresses: const <String>['192.168.1.20:8765'],
          deviceId: 'device-host',
          displayName: '收银主机',
        ),
      ),
    );

    final StoreConfig reloaded = await repository.load();
    expect(reloaded.isHubTerminal, isTrue);
    expect(reloaded.hub?.deviceId, 'device-host');
    expect(reloaded.hub?.displayName, '收银主机');
    expect(reloaded.hub?.addresses, <String>['192.168.1.20:8765']);
  });

  test('配置损坏时重建默认配置', () async {
    final InMemoryStoreConfigLocalStore localStore =
        InMemoryStoreConfigLocalStore();
    localStore.content = '{"version":1,"store_id":"broken"}';
    final StoreConfigRepository repository = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-a',
    );

    final StoreConfig config = await repository.load();

    expect(config.topology, StoreTopology.standalone);
    expect(localStore.writeCount, 1);
  });

  test('店铺或设备变化时重建默认配置', () async {
    final InMemoryStoreConfigLocalStore localStore =
        InMemoryStoreConfigLocalStore();
    final StoreConfigRepository first = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-old',
    );
    await first.save((await first.load()).enableStoreHost());

    final StoreConfigRepository second = StoreConfigRepository(
      localStore: localStore,
      storeId: 'store-1',
      deviceId: 'device-new',
    );
    final StoreConfig config = await second.load();

    expect(config.deviceId, 'device-new');
    expect(config.topology, StoreTopology.standalone);
    expect(config.role, StoreRole.terminal);
  });

  test('拒绝保存其他店铺或设备的配置', () async {
    final StoreConfigRepository repository = StoreConfigRepository(
      localStore: InMemoryStoreConfigLocalStore(),
      storeId: 'store-1',
      deviceId: 'device-a',
    );

    expect(
      () => repository.save(
        StoreConfig.initial(storeId: 'store-2', deviceId: 'device-a'),
      ),
      throwsArgumentError,
    );
    expect(
      () => repository.save(
        StoreConfig.initial(storeId: 'store-1', deviceId: 'device-b'),
      ),
      throwsArgumentError,
    );
  });
}
