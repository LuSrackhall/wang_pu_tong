import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';

import 'pairing_test_support.dart';

void main() {
  late InMemoryPairingLocalStore localStore;
  late FakePeerDiscoveryService discovery;
  late PairingRepository repository;
  late SqliteEventStore eventStore;
  late ProviderContainer container;

  setUp(() {
    localStore = InMemoryPairingLocalStore();
    discovery = FakePeerDiscoveryService();
    eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'ledger-device',
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'test',
        'value': <String, Object?>{'index': 1},
        'operator_id': 'test',
      },
    );
    repository = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'ledger-device',
      defaultDisplayName: '本机设备',
    );
    container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => eventStore),
        pairingRepositoryProvider.overrideWith((Ref ref) async => repository),
        peerDiscoveryServiceProvider.overrideWithValue(discovery),
        localAddressesProvider.overrideWith(
          (Ref ref) async => <String>['192.168.1.10:8765'],
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await discovery.dispose();
    eventStore.database.dispose();
  });

  Future<PairingState> loadState() {
    return container.read(pairingControllerProvider.future);
  }

  Future<PairingInvite> peerInvite({
    String deviceId = 'peer-device',
    String displayName = '收银副机',
    String storeId = 'store-1',
    Duration ttl = PairingInvite.defaultTtl,
    DateTime? now,
  }) async {
    final DeviceIdentity identity = await DeviceIdentity.create(
      deviceId: deviceId,
      displayName: displayName,
    );
    return PairingInvite.createSigned(
      identity: identity,
      storeId: storeId,
      addresses: const <String>['192.168.1.20:8765'],
      ttl: ttl,
      now: now,
    );
  }

  test('初始化时生成身份、配对码并启动发现服务', () async {
    final PairingState state = await loadState();

    expect(state.identity.deviceId, 'ledger-device');
    expect(state.identity.displayName, '本机设备');
    expect(state.invite.storeId, 'store-1');
    expect(state.invite.addresses, <String>['192.168.1.10:8765']);
    expect(state.pairedDevices, isEmpty);
    expect(discovery.started, isTrue);
  });

  test('通过配对码添加设备并持久化', () async {
    await loadState();
    final PairingInvite invite = await peerInvite();

    final PairedDevice device = await container
        .read(pairingControllerProvider.notifier)
        .pairWithCode(invite.encode());

    expect(device.deviceId, 'peer-device');
    expect(device.displayName, '收银副机');
    final PairingState state = container
        .read(pairingControllerProvider)
        .requireValue;
    expect(state.pairedDevices, hasLength(1));
    expect(state.pairedDevices.single.addresses, <String>['192.168.1.20:8765']);

    final PairingConfig persisted = await repository.load();
    expect(persisted.registry.find('peer-device'), isNotNull);
  });

  test('拒绝自身、过期与其他店铺的配对码', () async {
    final PairingState state = await loadState();
    final PairingController controller = container.read(
      pairingControllerProvider.notifier,
    );

    final PairingInvite selfInvite = PairingInvite.create(
      identity: state.identity,
      storeId: 'store-1',
      addresses: const <String>[],
    );
    await expectLater(
      controller.pairWithCode(selfInvite.encode()),
      throwsA(
        isA<PairingException>().having(
          (PairingException error) => error.code,
          'code',
          PairingErrorCode.selfPairing,
        ),
      ),
    );

    final PairingInvite expired = await peerInvite(
      now: DateTime.now().toUtc().subtract(
        PairingInvite.defaultTtl + const Duration(minutes: 1),
      ),
    );
    await expectLater(
      controller.pairWithCode(expired.encode()),
      throwsA(
        isA<PairingException>().having(
          (PairingException error) => error.code,
          'code',
          PairingErrorCode.expired,
        ),
      ),
    );

    final PairingInvite foreignStore = await peerInvite(storeId: 'store-2');
    await expectLater(
      controller.pairWithCode(foreignStore.encode()),
      throwsA(
        isA<PairingException>().having(
          (PairingException error) => error.code,
          'code',
          PairingErrorCode.storeMismatch,
        ),
      ),
    );
  });

  test('解除配对并从持久化中移除', () async {
    await loadState();
    final PairingController controller = container.read(
      pairingControllerProvider.notifier,
    );
    final PairingInvite invite = await peerInvite();
    await controller.pairWithCode(invite.encode());

    await controller.unpair('peer-device');

    final PairingState state = container
        .read(pairingControllerProvider)
        .requireValue;
    expect(state.pairedDevices, isEmpty);
    final PairingConfig persisted = await repository.load();
    expect(persisted.registry.find('peer-device'), isNull);
  });

  test('手动 IP 兜底地址排在连接候选首位', () async {
    await loadState();
    final PairingController controller = container.read(
      pairingControllerProvider.notifier,
    );
    final PairingInvite invite = await peerInvite();
    await controller.pairWithCode(invite.encode());

    await controller.setManualAddress('peer-device', '10.0.0.5');

    final PairingState state = container
        .read(pairingControllerProvider)
        .requireValue;
    expect(state.pairedDevices.single.addresses.first, '10.0.0.5:8765');
  });

  test('发现同店铺设备后更新发现列表与最近发现时间', () async {
    await loadState();
    final PairingInvite invite = await peerInvite();
    await container
        .read(pairingControllerProvider.notifier)
        .pairWithCode(invite.encode());

    final DateTime seenAt = DateTime.utc(2026, 12, 13, 3, 0, 0);
    discovery.emit(
      DiscoveredPeer(
        deviceId: 'peer-device',
        displayName: '收银副机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: seenAt,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final PairingState state = container
        .read(pairingControllerProvider)
        .requireValue;
    expect(state.discoveredPeers, hasLength(1));
    expect(state.discoveredPeers.single.deviceId, 'peer-device');
    expect(state.lastSeenFor('peer-device'), seenAt);
  });

  test('发现设备新地址后防抖持久化', () async {
    await loadState();
    final PairingInvite invite = await peerInvite();
    await container
        .read(pairingControllerProvider.notifier)
        .pairWithCode(invite.encode());

    discovery.emit(
      DiscoveredPeer(
        deviceId: 'peer-device',
        displayName: '收银副机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.99:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13, 4, 0, 0),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));

    final PairingConfig persisted = await repository.load();
    expect(
      persisted.registry.find('peer-device')?.addresses,
      contains('192.168.1.99:8765'),
    );
  });

  test('发现设备地址未变化时不重复写盘', () async {
    await loadState();
    final PairingInvite invite = await peerInvite();
    await container
        .read(pairingControllerProvider.notifier)
        .pairWithCode(invite.encode());
    final int writeCountAfterPairing = localStore.writeCount;

    discovery.emit(
      DiscoveredPeer(
        deviceId: 'peer-device',
        displayName: '收银副机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13, 4, 0, 0),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(localStore.writeCount, writeCountAfterPairing);
  });

  test('修改设备名称会刷新显示名称与配对码', () async {
    final PairingState before = await loadState();
    await container
        .read(pairingControllerProvider.notifier)
        .renameDevice('前台收银机');

    final PairingState after = container
        .read(pairingControllerProvider)
        .requireValue;
    expect(after.identity.displayName, '前台收银机');
    expect(after.invite.deviceName, '前台收银机');
    expect(after.invite.nonce, isNot(before.invite.nonce));
  });

  test('拒绝签名被篡改的配对码', () async {
    await loadState();
    final PairingInvite invite = await peerInvite();
    final Map<String, Object?> tampered = Map<String, Object?>.from(
      invite.toJson(),
    );
    tampered['device_name'] = '冒名设备';
    final String code = PairingInvite.fromJson(tampered).encode();

    await expectLater(
      container.read(pairingControllerProvider.notifier).pairWithCode(code),
      throwsA(
        isA<PairingException>().having(
          (PairingException error) => error.code,
          'code',
          PairingErrorCode.invalidSignature,
        ),
      ),
    );
    expect(
      container.read(pairingControllerProvider).requireValue.pairedDevices,
      isEmpty,
    );
    expect((await repository.load()).registry.devices, isEmpty);
  });
}
