// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/shifts/shift_page.dart';

void main() {
  late SqliteEventStore store;
  late ShiftRepository shiftRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    shiftRepository = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 2, 3, 10, 30),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  Future<void> pumpCheckout(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => CheckoutRepository(
              eventStore: store,
              localStore: CheckoutLocalStore(store.database),
              productRepository: ProductRepository(
                eventStore: store,
                projectionStore: SqliteProjectionStore(store),
                storeId: 'store-test',
                deviceId: 'device-test',
                clock: () => DateTime.utc(2026, 2, 3, 10, 30),
              ),
              permissions: CheckoutPermissions(store),
              storeId: 'store-test',
              deviceId: 'device-test',
            ),
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => ProductRepository(
              eventStore: store,
              projectionStore: SqliteProjectionStore(store),
              storeId: 'store-test',
              deviceId: 'device-test',
              clock: () => DateTime.utc(2026, 2, 3, 10, 30),
            ),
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

  testWidgets('收银页关班成功后显示关班结果与差异汇总', (WidgetTester tester) async {
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(500),
    );
    await pumpCheckout(tester);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '493',
    );
    await tester.pumpAndSettle();
    expect(find.text('差异预览：-7.00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      '顾客少付',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-variance-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('shift-close-result-panel')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('shift-close-result-title')),
          )
          .data,
      '关班成功',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('shift-close-result-summary')),
          )
          .data,
      '班次汇总：应有现金 500.00 · 实收现金 493.00 · 现金差异 -7.00',
    );

    // 结果面板不是瞬时提示：多秒后仍可查看。
    await tester.pump(const Duration(seconds: 10));
    expect(
      find.byKey(const ValueKey<String>('shift-close-result-panel')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-result-dismiss')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('shift-close-result-panel')),
      findsNothing,
    );
  });

  testWidgets('班次管理页关班成功后显示关班结果与差异汇总', (WidgetTester tester) async {
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(500),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => CheckoutRepository(
              eventStore: store,
              localStore: CheckoutLocalStore(store.database),
              productRepository: ProductRepository(
                eventStore: store,
                projectionStore: SqliteProjectionStore(store),
                storeId: 'store-test',
                deviceId: 'device-test',
                clock: () => DateTime.utc(2026, 2, 3, 10, 30),
              ),
              permissions: CheckoutPermissions(store),
              storeId: 'store-test',
              deviceId: 'device-test',
            ),
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
        ],
        child: const MaterialApp(home: ShiftPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('shift-page-close')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '493',
    );
    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      '顾客少付',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-variance-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('shift-close-result-panel')),
      findsOneWidget,
    );
    expect(find.text('关班成功'), findsOneWidget);
    expect(find.textContaining('现金差异 -7.00'), findsOneWidget);
  });
}
