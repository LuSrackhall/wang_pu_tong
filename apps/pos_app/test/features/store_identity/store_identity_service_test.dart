import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/store_identity/data/store_identity_service.dart';

void main() {
  late SqliteEventStore store;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
  });

  tearDown(() {
    store.database.dispose();
  });

  void appendLocalEvent() {
    store.appendNew(
      storeId: legacyStoreIdPlaceholder,
      deviceId: 'device-legacy',
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'legacy',
        'value': <String, Object?>{'index': 1},
        'operator_id': 'test',
      },
    );
  }

  test('空账本首次初始化生成 UUIDv7 店铺 ID 并持久化', () {
    final service = StoreIdentityService();

    final StoreIdentity identity = service.ensureInitialized(store);

    expect(StoreIdentity.isMultiDeviceAllowedStoreId(identity.storeId), isTrue);
    expect(isValidEventId(identity.storeId), isTrue);
    expect(identity.source, StoreIdentitySource.created);
    expect(store.meta(StoreIdentityService.storeIdKey), identity.storeId);
    expect(
      store.meta(StoreIdentityService.sourceKey),
      StoreIdentitySource.created.wireName,
    );
    expect(store.meta(StoreIdentityService.createdAtKey), isNotNull);
    expect(store.count(), 0);
  });

  test('重复初始化幂等，不重新生成店铺 ID', () {
    final StoreIdentityService first = StoreIdentityService();
    final StoreIdentity initial = first.ensureInitialized(store);

    final StoreIdentity again = first.ensureInitialized(store);
    final StoreIdentity otherService = StoreIdentityService().ensureInitialized(
      store,
    );

    expect(again.storeId, initial.storeId);
    expect(again.createdAt, initial.createdAt);
    expect(otherService.storeId, initial.storeId);
    expect(otherService.createdAt, initial.createdAt);
    expect(store.meta(StoreIdentityService.storeIdKey), initial.storeId);
  });

  test('已有 local-store 历史的账本标记 legacy-local 并禁止多机', () {
    appendLocalEvent();

    final StoreIdentity identity = StoreIdentityService().ensureInitialized(
      store,
    );

    expect(identity.storeId, legacyStoreIdPlaceholder);
    expect(identity.source, StoreIdentitySource.legacyLocal);
    expect(identity.isLegacyLocal, isTrue);
    expect(identity.isMultiDeviceAllowed, isFalse);
    expect(
      store.meta(StoreIdentityService.sourceKey),
      StoreIdentitySource.legacyLocal.wireName,
    );
    expect(store.count(), 1, reason: '历史事件不允许被重写或删除');

    final StoreIdentityService service = StoreIdentityService();
    service.ensureInitialized(store);
    expect(
      () => service.assertMultiDeviceAllowed(),
      throwsA(isA<StoreIdentityException>()),
    );
    expect(service.createStore, throwsA(isA<StoreIdentityException>()));
    expect(
      () => service.joinStore('store-joined'),
      throwsA(isA<StoreIdentityException>()),
    );
    expect(
      store.meta(StoreIdentityService.storeIdKey),
      legacyStoreIdPlaceholder,
    );
  });

  test('显式建店仅允许空账本', () {
    final StoreIdentityService service = StoreIdentityService();
    service.ensureInitialized(store);

    final StoreIdentity created = service.createStore();
    expect(isValidEventId(created.storeId), isTrue);
    expect(created.source, StoreIdentitySource.created);
    expect(store.meta(StoreIdentityService.storeIdKey), created.storeId);

    appendLocalEvent();
    expect(service.createStore, throwsA(isA<StoreIdentityException>()));
  });

  test('加入店铺仅允许空账本，空账本可覆盖自动创建的占位身份', () {
    final StoreIdentityService service = StoreIdentityService();
    final StoreIdentity autoCreated = service.ensureInitialized(store);

    final StoreIdentity joined = service.joinStore('store-hub-001');
    expect(joined.storeId, 'store-hub-001');
    expect(joined.source, StoreIdentitySource.joined);
    expect(
      joined.storeId,
      isNot(autoCreated.storeId),
      reason: '入店后用店主机店铺 ID 替换自动创建的 ID',
    );
    expect(store.meta(StoreIdentityService.storeIdKey), 'store-hub-001');
    expect(
      store.meta(StoreIdentityService.sourceKey),
      StoreIdentitySource.joined.wireName,
    );
    expect(
      StoreIdentityService().ensureInitialized(store).storeId,
      'store-hub-001',
    );

    appendLocalEvent();
    expect(
      () => service.joinStore('store-other'),
      throwsA(isA<StoreIdentityException>()),
    );
  });

  test('拒绝空店铺 ID 或 local-store 占位值作为入店 ID', () {
    final StoreIdentityService service = StoreIdentityService();
    service.ensureInitialized(store);

    expect(
      () => service.joinStore('  '),
      throwsA(isA<StoreIdentityException>()),
    );
    expect(
      () => service.joinStore(legacyStoreIdPlaceholder),
      throwsA(isA<StoreIdentityException>()),
    );
  });

  test('真实店铺身份允许多机拓扑', () {
    final StoreIdentityService service = StoreIdentityService();
    final StoreIdentity identity = service.ensureInitialized(store);

    expect(identity.isMultiDeviceAllowed, isTrue);
    expect(() => service.assertMultiDeviceAllowed(), returnsNormally);
    expect(
      () => StoreIdentity.assertMultiDeviceAllowedForStoreId(identity.storeId),
      returnsNormally,
    );
  });
}
