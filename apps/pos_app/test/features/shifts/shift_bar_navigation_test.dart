// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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

DateTime _fixedClock() => DateTime.utc(2026, 12, 19, 4, 18);

void main() {
  late SqliteEventStore store;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late ShiftRepository shiftRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    shiftRepository = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  List<Override> overrides() => <Override>[
    checkoutRepositoryProvider.overrideWith(
      (Ref ref) async => checkoutRepository,
    ),
    shiftRepositoryProvider.overrideWith((Ref ref) async => shiftRepository),
    productRepositoryProvider.overrideWith(
      (Ref ref) async => productRepository,
    ),
    barcodeScanPlatformProvider.overrideWithValue(const BarcodeScanPlatform()),
  ];

  testWidgets('收银页顶部班次信息条有可点击入口并跳转班次管理', (WidgetTester tester) async {
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();

    final Finder label = find.byKey(
      const ValueKey<String>('shift-current-label'),
    );
    expect(label, findsOneWidget);
    expect(
      find.ancestor(of: label, matching: find.byType(InkWell)),
      findsOneWidget,
    );

    final SemanticsHandle semantics = tester.ensureSemantics();
    final SemanticsData semanticsData = tester
        .getSemantics(label)
        .getSemanticsData();
    expect(semanticsData.hasAction(SemanticsAction.tap), isTrue);
    expect(semanticsData.flagsCollection.isButton, isTrue);
    semantics.dispose();

    await tester.tap(label);
    await tester.pumpAndSettle();

    expect(find.byType(ShiftPage), findsOneWidget);
    expect(find.text('班次管理'), findsOneWidget);
  });

  testWidgets('收银页顶部班次信息条经 GoRouter 跳转 /settings/shifts', (
    WidgetTester tester,
  ) async {
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    final GoRouter router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (BuildContext context, GoRouterState state) =>
              const CheckoutPage(),
        ),
        GoRoute(
          path: '/settings/shifts',
          builder: (BuildContext context, GoRouterState state) =>
              const ShiftPage(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('shift-current-label')));
    await tester.pumpAndSettle();

    expect(find.byType(ShiftPage), findsOneWidget);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/settings/shifts',
    );
  });
}
