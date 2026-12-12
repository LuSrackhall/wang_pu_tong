import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';

import 'pairing_test_support.dart';

void main() {
  test('首次加载生成基于账本设备 ID 的身份并落盘', () async {
    final InMemoryPairingLocalStore localStore = InMemoryPairingLocalStore();
    final PairingRepository repository = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'ledger-device',
      defaultDisplayName: '本机设备',
    );

    final PairingConfig config = await repository.load();

    expect(config.identity.deviceId, 'ledger-device');
    expect(config.identity.displayName, '本机设备');
    expect(config.registry.devices, isEmpty);
    expect(localStore.content, isNotNull);
    expect(localStore.writeCount, 1);

    final PairingConfig reloaded = await repository.load();
    expect(
      reloaded.identity.keyPair.publicKey,
      config.identity.keyPair.publicKey,
    );
    expect(localStore.writeCount, 1);
  });

  test('保存后的配对记录可恢复', () async {
    final InMemoryPairingLocalStore localStore = InMemoryPairingLocalStore();
    final PairingRepository repository = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'ledger-device',
      defaultDisplayName: '本机设备',
    );
    final PairingConfig config = await repository.load();
    config.registry.pair(
      PairedDevice(
        deviceId: 'peer-device',
        displayName: '收银副机',
        publicKey: 'peer-public-key',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        pairedAt: DateTime.utc(2026, 12, 13, 1, 0, 0),
      ),
    );
    await repository.save(config);

    final PairingConfig reloaded = await repository.load();
    expect(reloaded.registry.find('peer-device'), isNotNull);
    expect(reloaded.registry.find('peer-device')?.displayName, '收银副机');
  });

  test('配置损坏时重建身份', () async {
    final InMemoryPairingLocalStore localStore = InMemoryPairingLocalStore();
    localStore.content = '{"version":1,"identity":"broken"}';
    final PairingRepository repository = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'ledger-device',
      defaultDisplayName: '本机设备',
    );

    final PairingConfig config = await repository.load();

    expect(config.identity.deviceId, 'ledger-device');
    expect(config.registry.devices, isEmpty);
    expect(localStore.writeCount, 1);
  });

  test('账本设备 ID 变化时重建身份并清空旧配对', () async {
    final InMemoryPairingLocalStore localStore = InMemoryPairingLocalStore();
    final PairingRepository first = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'old-device',
      defaultDisplayName: '本机设备',
    );
    final PairingConfig oldConfig = await first.load();
    oldConfig.registry.pair(
      PairedDevice(
        deviceId: 'peer-device',
        displayName: '收银副机',
        publicKey: 'peer-public-key',
        storeId: 'store-1',
        addresses: const <String>[],
        pairedAt: DateTime.utc(2026, 12, 13, 1, 0, 0),
      ),
    );
    await first.save(oldConfig);

    final PairingRepository second = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'new-device',
      defaultDisplayName: '本机设备',
    );
    final PairingConfig newConfig = await second.load();

    expect(newConfig.identity.deviceId, 'new-device');
    expect(newConfig.registry.devices, isEmpty);
  });
}
