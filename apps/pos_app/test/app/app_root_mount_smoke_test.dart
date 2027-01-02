// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_check_scheduler.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;
  int writeCount = 0;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
    writeCount += 1;
  }
}

class _SmokeFakes {
  late final SqliteEventStore store;
  late final ProductRepository productRepository;
  late final CheckoutRepository checkoutRepository;
  late final StockRepository stockRepository;
  late final _MemorySettingsStore memoryStore;
  late final UpdateCheckScheduler scheduler;

  _SmokeFakes() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    stockRepository = StockRepository.open(
      store,
      projectionStore: SqliteProjectionStore(store),
    );
    memoryStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.edge),
    );
    scheduler = UpdateCheckScheduler(
      settingsStore: memoryStore,
      isAndroid: false,
      checkForUpdate: () async =>
          throw StateError('smoke test should not auto check'),
    );
    addTearDown(scheduler.dispose);
  }
}

Future<ProviderContainer> _pumpWangPuTongApp(
  WidgetTester tester,
  _SmokeFakes fakes,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => fakes.store),
        productRepositoryProvider.overrideWith(
          (Ref ref) async => fakes.productRepository,
        ),
        checkoutRepositoryProvider.overrideWith(
          (Ref ref) async => fakes.checkoutRepository,
        ),
        stockRepositoryProvider.overrideWith(
          (Ref ref) async => fakes.stockRepository,
        ),
        isAndroidPlatformProvider.overrideWithValue(false),
        updateFeatureIsAndroidProvider.overrideWithValue(false),
        updateSettingsStoreProvider.overrideWithValue(fakes.memoryStore),
        updateCheckSchedulerProvider.overrideWithValue(fakes.scheduler),
      ],
      child: const WangPuTongApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
    listen: false,
  );
}

void main() {
  testWidgets('resumed 首帧初值与运行期生命周期 observer 双向更新', (
    WidgetTester tester,
  ) async {
    final _SmokeFakes fakes = _SmokeFakes();
    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final ProviderContainer container = await _pumpWangPuTongApp(tester, fakes);

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(container.read(appForegroundProvider), isTrue);

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(container.read(appForegroundProvider), isFalse);

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(container.read(appForegroundProvider), isTrue);

    await tester.pump();
  });

  testWidgets('inactive 非 resumed 初值为 false 并以 resumed 收尾', (
    WidgetTester tester,
  ) async {
    final _SmokeFakes fakes = _SmokeFakes();
    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);

    final ProviderContainer container = await _pumpWangPuTongApp(tester, fakes);

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(container.read(appForegroundProvider), isFalse);

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('lifecycleState 为 null 时前台初值为 true', (WidgetTester tester) async {
    final _SmokeFakes fakes = _SmokeFakes();
    final ProviderContainer container = await _pumpWangPuTongApp(tester, fakes);

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(container.read(appForegroundProvider), isTrue);
  });
}
