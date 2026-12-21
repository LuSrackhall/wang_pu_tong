// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_page.dart';
import 'package:pos_app/features/stock/stock_unpack_page.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository products;
  late StockRepository stock;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  ({StockUnitRecord source, StockUnitRecord target}) createPair() {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final source = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
    );
    final target = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
    );
    stock.createStockUnitPair(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
      operatorId: '店员',
    );
    stock.recordMovement(
      stockUnitId: source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    return (source: source, target: target);
  }

  Future<void> pumpPage(WidgetTester tester, String sourceStockUnitId) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnpackPage(sourceStockUnitId: sourceStockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('拆箱单页填写实点并确认后源 −1、目标 +actual_qty', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('拆箱单'), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('可口可乐（条码 BC-BOTTLE · 瓶）').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
      '5',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-note-field')),
      '实点 5 瓶',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-authorizer-field')),
      '店长',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-pin-field')),
      '8888',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
    );
    await tester.pumpAndSettle();

    expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
    expect(stock.stockItem(pair.target.stockUnitId)!.quantity, 5);
    expect(stock.stockUnpacksFor(pair.source.stockUnitId), hasLength(1));
  });

  testWidgets('拆箱单页实点 0 未填备注被表单校验拦截', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('可口可乐（条码 BC-BOTTLE · 瓶）').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
      '0',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
    );
    await tester.pumpAndSettle();

    expect(find.text('实点数量为 0 时必须填写备注'), findsOneWidget);
    expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 2);
    expect(stock.stockItem(pair.target.stockUnitId)!.quantity, 0);
  });

  testWidgets('库存页有拆箱单入口', (WidgetTester tester) async {
    createPair();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: StockPage()),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(
      const ValueKey<String>('stock-unpack-entry-button'),
    );
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('拆箱单'), findsWidgets);
  });
}
