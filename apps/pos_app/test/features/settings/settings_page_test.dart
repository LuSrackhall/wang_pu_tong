// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/app/device/device_info.dart';
import 'package:pos_app/app/logging/app_logger.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';

void main() {
  testWidgets('设置页可进入设备信息页', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          deviceInfoProvider.overrideWith(
            (Ref ref) async => const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();
    expect(find.text('设备信息'), findsOneWidget);
    expect(find.text('设备配对'), findsOneWidget);
    expect(find.text('同步状态'), findsOneWidget);
    expect(find.text('店主机角色'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('诊断日志'), 200);
    expect(find.text('诊断日志'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('关于'), 200);
    expect(find.text('关于'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('设备信息'), -200);
    await tester.ensureVisible(find.text('设备信息'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('设备信息'));
    await tester.pumpAndSettle();
    expect(find.text('9.9.9'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
  });

  testWidgets('设置页可修改管理授权码且旧码失效', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          deviceInfoProvider.overrideWith(
            (Ref ref) async => const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('settings-change-pin')),
      200,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('settings-change-pin')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('settings-change-pin')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('change-pin-old')),
      CheckoutPermissions.defaultManagerPin,
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('change-pin-new')),
      '4321',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('change-pin-confirm')),
      '4321',
    );
    await tester.tap(find.byKey(const ValueKey<String>('change-pin-submit')));
    await tester.pumpAndSettle();

    expect(find.text('管理授权码已更新'), findsOneWidget);
    expect(checkoutRepository.verifyManagerPin('4321'), isTrue);
    expect(
      checkoutRepository.verifyManagerPin(
        CheckoutPermissions.defaultManagerPin,
      ),
      isFalse,
    );
  });

  testWidgets('设置页可首次设置管理授权码（旧授权码留空）', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          deviceInfoProvider.overrideWith(
            (Ref ref) async => const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(checkoutRepository.isManagerPinConfigured, isFalse);
    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('settings-change-pin')),
      200,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('settings-change-pin')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('settings-change-pin')));
    await tester.pumpAndSettle();

    expect(find.textContaining('8888'), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey<String>('change-pin-new')),
      '2468',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('change-pin-confirm')),
      '2468',
    );
    await tester.tap(find.byKey(const ValueKey<String>('change-pin-submit')));
    await tester.pumpAndSettle();

    expect(find.text('管理授权码已更新'), findsOneWidget);
    expect(checkoutRepository.isManagerPinConfigured, isTrue);
    expect(checkoutRepository.verifyManagerPin('2468'), isTrue);
  });

  testWidgets('设置页可通过邀请码加入店铺', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          deviceInfoProvider.overrideWith(
            (Ref ref) async => const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('store-identity-join')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('store-identity-join-input')),
      'store-joined-001',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('store-identity-join-submit')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已加入店铺 store-joined-001'), findsOneWidget);
    expect(find.text('店铺 ID：store-joined-001'), findsOneWidget);
    expect(store.meta('store_id'), 'store-joined-001');
  });

  testWidgets('设置页展示真实店铺 ID', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-real-001');
    final productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-real-001',
      deviceId: 'device-test',
    );
    final checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-real-001',
      deviceId: 'device-test',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          deviceInfoProvider.overrideWith(
            (Ref ref) async => const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();

    expect(find.text('店铺身份'), findsOneWidget);
    expect(find.text('店铺 ID：store-real-001'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('store-identity-copy')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('store-identity-create')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('store-identity-join')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('store-identity-legacy-warning')),
      findsNothing,
    );
  });
}
