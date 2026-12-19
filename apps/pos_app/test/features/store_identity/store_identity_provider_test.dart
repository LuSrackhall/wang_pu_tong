import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/returns/data/returns_repository.dart';
import 'package:pos_app/features/returns/data/returns_repository_provider.dart';
import 'package:pos_app/features/settings/application/store_role_controller.dart';
import 'package:pos_app/features/settings/data/store_config_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/store_identity/application/store_identity_providers.dart';
import 'package:pos_app/features/store_identity/data/store_identity_service.dart';

import '../pairing/pairing_test_support.dart';

void main() {
  test('各仓储与配对/店铺配置 Provider 解析到同一真实店铺 ID', () async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    store.setMeta('device_id', 'device-test');
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        pairingLocalStoreProvider.overrideWithValue(
          InMemoryPairingLocalStore(),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      store.database.dispose();
    });

    final StoreIdentity identity = await container.read(
      storeIdentityProvider.future,
    );
    expect(StoreIdentity.isMultiDeviceAllowedStoreId(identity.storeId), isTrue);
    expect(isValidEventId(identity.storeId), isTrue);

    final PairingRepository pairingRepository = await container.read(
      pairingRepositoryProvider.future,
    );
    final StoreConfigRepository storeConfigRepository = await container.read(
      storeConfigRepositoryProvider.future,
    );
    final ProductRepository product = await container.read(
      productRepositoryProvider.future,
    );
    final CheckoutRepository checkout = await container.read(
      checkoutRepositoryProvider.future,
    );
    final ReturnsRepository returns = await container.read(
      returnsRepositoryProvider.future,
    );
    final StockRepository stock = await container.read(
      stockRepositoryProvider.future,
    );
    final ShiftRepository shift = await container.read(
      shiftRepositoryProvider.future,
    );

    final List<String> storeIds = <String>[
      pairingRepository.storeId,
      storeConfigRepository.storeId,
      product.storeId,
      checkout.storeId,
      returns.storeId,
      stock.storeId,
      shift.storeId,
    ];
    for (final String storeId in storeIds) {
      expect(storeId, identity.storeId);
    }
    expect(store.meta('store_id'), identity.storeId);
    expect(store.meta('store_id'), isNot(legacyStoreIdPlaceholder));
  });

  test('空账本扫描其他店铺邀请时自动入店并完成配对', () async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    store.setMeta('device_id', 'ledger-device');
    final discovery = FakePeerDiscoveryService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        pairingLocalStoreProvider.overrideWithValue(
          InMemoryPairingLocalStore(),
        ),
        peerDiscoveryServiceProvider.overrideWithValue(discovery),
        localAddressesProvider.overrideWith(
          (Ref ref) async => <String>['192.168.1.10:8765'],
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await discovery.dispose();
      store.database.dispose();
    });

    final PairingState state = await container.read(
      pairingControllerProvider.future,
    );
    expect(state.invite.storeId, isNot(legacyStoreIdPlaceholder));

    final DeviceIdentity peerIdentity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '店主机',
    );
    final PairingInvite invite = await PairingInvite.createSigned(
      identity: peerIdentity,
      storeId: 'store-hub-xyz',
      addresses: const <String>[],
    );

    final PairedDevice device = await container
        .read(pairingControllerProvider.notifier)
        .pairWithCode(invite.encode());

    expect(device.storeId, 'store-hub-xyz');
    expect(store.meta('store_id'), 'store-hub-xyz');
    expect(
      store.meta('store_identity_source'),
      StoreIdentitySource.joined.wireName,
    );
    final PairingRepository pairingRepository = await container.read(
      pairingRepositoryProvider.future,
    );
    expect(pairingRepository.storeId, 'store-hub-xyz');
  });

  test('历史 local-store 账本禁止配对', () async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    store.setMeta('device_id', 'ledger-device');
    store.appendNew(
      storeId: legacyStoreIdPlaceholder,
      deviceId: 'ledger-device',
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'legacy',
        'value': <String, Object?>{'index': 1},
        'operator_id': 'test',
      },
    );
    final discovery = FakePeerDiscoveryService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        pairingLocalStoreProvider.overrideWithValue(
          InMemoryPairingLocalStore(),
        ),
        peerDiscoveryServiceProvider.overrideWithValue(discovery),
        localAddressesProvider.overrideWith((Ref ref) async => <String>[]),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await discovery.dispose();
      store.database.dispose();
    });

    final PairingState state = await container.read(
      pairingControllerProvider.future,
    );
    expect(state.invite.storeId, legacyStoreIdPlaceholder);

    final DeviceIdentity peerIdentity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '其他店铺设备',
    );
    final PairingInvite invite = PairingInvite.create(
      identity: peerIdentity,
      storeId: 'store-other',
      addresses: const <String>[],
    );

    await expectLater(
      container
          .read(pairingControllerProvider.notifier)
          .pairWithCode(invite.encode()),
      throwsA(isA<StoreIdentityException>()),
    );
    expect(store.meta('store_id'), legacyStoreIdPlaceholder);
    expect(store.count(), 1);
  });

  test('不同真实店铺 ID 的已有数据设备拒绝配对', () async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    store.setMeta('device_id', 'ledger-device');
    store.setMeta('store_id', 'store-a');
    store.appendNew(
      storeId: 'store-a',
      deviceId: 'ledger-device',
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'existing',
        'value': <String, Object?>{'index': 1},
        'operator_id': 'test',
      },
    );
    final discovery = FakePeerDiscoveryService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        pairingLocalStoreProvider.overrideWithValue(
          InMemoryPairingLocalStore(),
        ),
        peerDiscoveryServiceProvider.overrideWithValue(discovery),
        localAddressesProvider.overrideWith((Ref ref) async => <String>[]),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await discovery.dispose();
      store.database.dispose();
    });

    final PairingState state = await container.read(
      pairingControllerProvider.future,
    );
    expect(state.invite.storeId, 'store-a');

    final DeviceIdentity peerIdentity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '其他店铺设备',
    );
    final PairingInvite invite = PairingInvite.create(
      identity: peerIdentity,
      storeId: 'store-b',
      addresses: const <String>[],
    );

    await expectLater(
      container
          .read(pairingControllerProvider.notifier)
          .pairWithCode(invite.encode()),
      throwsA(
        isA<PairingException>().having(
          (PairingException error) => error.code,
          'code',
          PairingErrorCode.storeMismatch,
        ),
      ),
    );
    expect(store.meta('store_id'), 'store-a');
    expect(store.count(), 1);
  });

  test('空账本缺少 device_id 时，店铺配置与配对仓储自动补建 device_id', () async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    expect(store.meta('device_id'), isNull);
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        pairingLocalStoreProvider.overrideWithValue(
          InMemoryPairingLocalStore(),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      store.database.dispose();
    });

    final StoreConfigRepository storeConfig = await container.read(
      storeConfigRepositoryProvider.future,
    );
    final String? deviceId = store.meta('device_id');
    expect(deviceId, isNotNull);
    expect(deviceId, isNotEmpty);
    expect(storeConfig.deviceId, deviceId);

    final PairingRepository pairing = await container.read(
      pairingRepositoryProvider.future,
    );
    expect(pairing.ledgerDeviceId, deviceId);
  });
}
