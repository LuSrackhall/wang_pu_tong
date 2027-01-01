import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/sync/application/sync_status_controller.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

CartDraft _cart({bool empty = true}) {
  final DateTime now = DateTime.utc(2027, 1, 1, 10);
  return CartDraft(
    draftId: 'draft-1',
    saleId: 'sale-1',
    status: DraftStatus.active,
    note: '',
    createdAt: now,
    updatedAt: now,
    lines: empty
        ? const <CheckoutLine>[]
        : const <CheckoutLine>[
            CheckoutLine(
              stockUnitId: 'su-1',
              sku: '6901234567890',
              name: '测试商品',
              qty: 1,
              unitPrice: Money.cents(350),
            ),
          ],
  );
}

SyncStatusState _syncState({bool syncing = false}) {
  return SyncStatusState(
    peers: const <SyncPeerView>[],
    syncingPeerIds: syncing ? const <String>{'peer-1'} : const <String>{},
    now: DateTime.utc(2027, 1, 1, 10),
    freshFor: const Duration(minutes: 5),
  );
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
  }
}

class _NeverCalledReleaseSource implements ReleaseSource {
  @override
  Future<List<ReleaseInfo>> fetchReleases() async =>
      throw StateError('should not be called');

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      const <String, String>{};
}

void main() {
  group('UpdateIdlePolicy 纯函数（plan-review F2 / OQ-022）', () {
    test('前台且非忙时才闲时；前台任一忙态非闲时；后台即使不忙也非闲时', () {
      expect(
        UpdateIdlePolicy.isIdleNow(isForeground: true, isBusy: false),
        isTrue,
      );
      expect(
        UpdateIdlePolicy.isIdleNow(isForeground: true, isBusy: true),
        isFalse,
      );
      expect(
        UpdateIdlePolicy.isIdleNow(isForeground: false, isBusy: false),
        isFalse,
      );
      expect(
        UpdateIdlePolicy.isIdleNow(isForeground: false, isBusy: true),
        isFalse,
      );
    });
  });

  group('UpdateBusyGate 三忙态 × 前后台组合', () {
    for (final bool foreground in <bool>[true, false]) {
      for (final bool cartBusy in <bool>[false, true]) {
        for (final bool checkoutBusy in <bool>[false, true]) {
          for (final bool syncBusy in <bool>[false, true]) {
            final bool anyBusy = cartBusy || checkoutBusy || syncBusy;
            final bool expectedIdle = foreground && !anyBusy;
            test(
              '前台=$foreground 购物车=$cartBusy 结账中=$checkoutBusy 同步=$syncBusy -> 忙=$anyBusy 闲=$expectedIdle',
              () {
                final UpdateBusyGate gate = UpdateBusyGate(
                  cartHasItems: () => cartBusy,
                  checkoutInProgress: () => checkoutBusy,
                  syncing: () => syncBusy,
                  isForeground: () => foreground,
                );
                expect(gate.isBusy(), anyBusy);
                expect(gate.isForeground(), foreground);
                expect(gate.isIdleNow(), expectedIdle);
              },
            );
          }
        }
      }
    }

    test('生命周期 paused / inactive / hidden / detached 均非前台故非闲时', () {
      for (final AppLifecycleState state in <AppLifecycleState>[
        AppLifecycleState.paused,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.detached,
      ]) {
        final UpdateBusyGate gate = UpdateBusyGate(
          cartHasItems: () => false,
          checkoutInProgress: () => false,
          syncing: () => false,
          isForeground: () => state == AppLifecycleState.resumed,
        );
        expect(gate.isBusy(), isFalse, reason: '$state');
        expect(gate.isIdleNow(), isFalse, reason: '$state');
      }
    });

    test('isForeground 默认读 WidgetsBinding lifecycleState（测试环境默认 resumed）', () {
      final UpdateBusyGate gate = UpdateBusyGate(
        cartHasItems: () => false,
        checkoutInProgress: () => false,
        syncing: () => false,
      );
      expect(gate.isBusy(), isFalse);
      expect(gate.isIdleNow(), isTrue);
    });
  });

  group('updateBusyGateProvider 三态响应', () {
    test('空购物车/无结账/无同步时非忙；购物车非空、结账中、同步中分别判忙', () {
      for (final String scenario in <String>['cart', 'checkout', 'sync']) {
        final ProviderContainer container = ProviderContainer(
          overrides: [
            checkoutControllerProvider.overrideWithBuild(
              (Ref ref, CheckoutController notifier) => CheckoutState(
                cart: _cart(empty: scenario != 'cart'),
                heldOrders: const <CartDraft>[],
              ),
            ),
            checkoutInProgressProvider.overrideWithBuild(
              (Ref ref, CheckoutInProgressNotifier notifier) =>
                  scenario == 'checkout',
            ),
            syncStatusControllerProvider.overrideWithBuild(
              (Ref ref, SyncStatusController notifier) =>
                  _syncState(syncing: scenario == 'sync'),
            ),
          ],
        );
        try {
          expect(container.read(updateBusyGateProvider).isBusy(), isTrue);
        } finally {
          container.dispose();
        }
      }

      final ProviderContainer idleContainer = ProviderContainer(
        overrides: [
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) =>
                CheckoutState(cart: _cart(), heldOrders: const <CartDraft>[]),
          ),
          checkoutInProgressProvider.overrideWithBuild(
            (Ref ref, CheckoutInProgressNotifier notifier) => false,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) =>
                _syncState(syncing: false),
          ),
        ],
      );
      addTearDown(idleContainer.dispose);
      expect(idleContainer.read(updateBusyGateProvider).isBusy(), isFalse);
      expect(idleContainer.read(updateBusyGateProvider).isIdleNow(), isTrue);
    });

    test('updateIdleEnvironmentProvider 与 appForegroundProvider 联动', () {
      final ProviderContainer container = ProviderContainer(
        overrides: [
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) =>
                CheckoutState(cart: _cart(), heldOrders: const <CartDraft>[]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(updateIdleEnvironmentProvider).isIdleNow, isTrue);
      container
          .read(appForegroundProvider.notifier)
          .setLifecycleState(AppLifecycleState.paused);
      expect(container.read(appForegroundProvider), isFalse);
      expect(
        container.read(updateIdleEnvironmentProvider).isForeground,
        isFalse,
      );
      expect(container.read(updateIdleEnvironmentProvider).isIdleNow, isFalse);

      container
          .read(appForegroundProvider.notifier)
          .setLifecycleState(AppLifecycleState.resumed);
      expect(container.read(updateIdleEnvironmentProvider).isIdleNow, isTrue);
    });

    testWidgets('watchIsBusy 与 watchIsIdleNow 在 widget 中响应状态变化', (
      WidgetTester tester,
    ) async {
      late bool busySeen;
      late bool idleSeen;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            checkoutControllerProvider.overrideWithBuild(
              (Ref ref, CheckoutController notifier) => CheckoutState(
                cart: _cart(empty: false),
                heldOrders: const <CartDraft>[],
              ),
            ),
          ],
          child: Consumer(
            builder: (BuildContext context, WidgetRef ref, Widget? child) {
              busySeen = UpdateBusyGate.watchIsBusy(ref);
              idleSeen = UpdateBusyGate.watchIsIdleNow(ref);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(busySeen, isTrue);
      expect(idleSeen, isFalse);

      final BuildContext context = tester.element(find.byType(Consumer));
      final ProviderContainer container = ProviderScope.containerOf(context);
      container.read(appForegroundProvider.notifier).setForeground(false);
      await tester.pump();
      expect(idleSeen, isFalse);
      expect(busySeen, isTrue);
    });
  });

  group('checkoutInProgressProvider 生命周期回归（AC-005）', () {
    late SqliteEventStore store;
    late ProductRepository productRepository;
    late CheckoutRepository checkoutRepository;
    late ShiftRepository shiftRepository;
    late StockRepository stockRepository;

    DateTime fixedClock() => DateTime.utc(2027, 1, 2, 10, 30);

    setUp(() {
      store = SqliteEventStore(openInMemoryLedgerDatabase());
      store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
      productRepository = ProductRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
        clock: fixedClock,
      );
      checkoutRepository = CheckoutRepository(
        eventStore: store,
        localStore: CheckoutLocalStore(store.database),
        productRepository: productRepository,
        permissions: CheckoutPermissions(store),
        storeId: 'store-test',
        deviceId: 'device-test',
        clock: fixedClock,
      );
      shiftRepository = ShiftRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
        clock: fixedClock,
      );
      stockRepository = StockRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
        clock: fixedClock,
      );
    });

    tearDown(() {
      store.database.dispose();
    });

    Future<void> pumpCheckout(
      WidgetTester tester, {
      CheckoutController Function()? checkoutControllerFactory,
    }) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            if (checkoutControllerFactory != null)
              checkoutControllerProvider.overrideWith(
                checkoutControllerFactory,
              ),
            checkoutRepositoryProvider.overrideWith(
              (Ref ref) async => checkoutRepository,
            ),
            shiftRepositoryProvider.overrideWith(
              (Ref ref) async => shiftRepository,
            ),
            productRepositoryProvider.overrideWith(
              (Ref ref) async => productRepository,
            ),
            stockRepositoryProvider.overrideWith(
              (Ref ref) async => stockRepository,
            ),
            barcodeScanPlatformProvider.overrideWithValue(
              const BarcodeScanPlatform(),
            ),
          ],
          child: const MaterialApp(home: CheckoutPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> addTestProductToCart(WidgetTester tester) async {
      final StockUnitRecord product = productRepository.createProduct(
        sku: '6901234567890',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
        initialStock: 2,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('checkout-barcode-field')),
        product.barcode,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('checkout-barcode-add')),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('支付弹窗取消不置位；结账执行期间为 true、完成后复位 false', (
      WidgetTester tester,
    ) async {
      shiftRepository.openShift(
        operatorId: '店员',
        openingCash: Money.fromYuan(0),
      );
      final Completer<void> started = Completer<void>();
      final Completer<void> gate = Completer<void>();
      await pumpCheckout(
        tester,
        checkoutControllerFactory: () =>
            _GatedCheckoutController(gate: gate, started: started),
      );
      await addTestProductToCart(tester);

      final BuildContext context = tester.element(find.byType(CheckoutPage));
      final ProviderContainer container = ProviderScope.containerOf(context);
      expect(container.read(checkoutInProgressProvider), isFalse);

      await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(container.read(checkoutInProgressProvider), isFalse);

      await tester.tap(find.widgetWithText(TextButton, '取消').last);
      await tester.pumpAndSettle();
      expect(container.read(checkoutInProgressProvider), isFalse);
      expect(started.isCompleted, isFalse, reason: '取消支付对话框不应进入结账');

      await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('checkout-payment-confirm')),
      );
      await started.future;
      await tester.pump();
      expect(
        container.read(checkoutInProgressProvider),
        isTrue,
        reason: 'CheckoutController.checkout() 执行期间全局结账中标记应为 true',
      );

      gate.complete();
      await tester.pumpAndSettle();
      expect(container.read(checkoutInProgressProvider), isFalse);
      expect(
        container.read(checkoutControllerProvider).value?.cart.isEmpty,
        isTrue,
      );
      expect(find.textContaining('结账成功'), findsWidgets);
    });

    testWidgets(
      'CheckoutController.checkout() 抛错后 finally 复位 checkoutInProgressProvider=false',
      (WidgetTester tester) async {
        // 不开班次：真实 CheckoutController.checkout() 在阻塞放行后抛「当前没有打开的班次，请先开班」。
        final Completer<void> started = Completer<void>();
        final Completer<void> gate = Completer<void>();
        await pumpCheckout(
          tester,
          checkoutControllerFactory: () =>
              _GatedCheckoutController(gate: gate, started: started),
        );
        await addTestProductToCart(tester);

        final BuildContext context = tester.element(find.byType(CheckoutPage));
        final ProviderContainer container = ProviderScope.containerOf(context);

        await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('checkout-payment-confirm')),
        );
        await started.future;
        await tester.pump();
        expect(container.read(checkoutInProgressProvider), isTrue);

        gate.complete();
        await tester.pumpAndSettle();
        expect(container.read(checkoutInProgressProvider), isFalse);
        expect(find.textContaining('当前没有打开的班次'), findsWidgets);
      },
    );
  });

  group('Windows 更新路径保持与新增设置共存（BR-004 / TS-002）', () {
    test('setChannel 仅更新渠道，不清空新增自动检查/忽略字段', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(
          channel: UpdateChannel.edge,
          autoCheckEnabled: false,
          autoCheckIntervalHours: 8,
          ignoredTag: 'edge-old',
        ),
      );
      final UpdateService service = UpdateService(
        source: _NeverCalledReleaseSource(),
        settingsStore: store,
      );
      await service.setChannel(UpdateChannel.stable);
      final UpdateSettings saved = await store.read();
      expect(saved.channel, UpdateChannel.stable);
      expect(saved.autoCheckEnabled, isFalse);
      expect(saved.autoCheckIntervalHours, 8);
      expect(saved.ignoredTag, 'edge-old');
    });
  });
}

class _GatedCheckoutController extends CheckoutController {
  _GatedCheckoutController({required this.gate, required this.started});

  final Completer<void> gate;
  final Completer<void> started;

  @override
  Future<CommitSaleResult> checkout({
    required String operatorId,
    required List<CheckoutPayment> payments,
  }) async {
    started.complete();
    await gate.future;
    return super.checkout(operatorId: operatorId, payments: payments);
  }
}
