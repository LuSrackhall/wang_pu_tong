// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_detail_page.dart';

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

  ProductRecord createProduct() {
    return products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
  }

  StockUnitRecord stockUnitOf(ProductRecord product) {
    final units = stock.listStockUnits(productId: product.productId);
    if (units.isNotEmpty) {
      return units.first;
    }
    return stock.createStockUnit(
      productId: product.productId,
      barcode: product.sku,
      unit: product.unit,
      priceCents: product.currentPrice.cents,
    );
  }

  Future<void> pumpDetailPage(WidgetTester tester, String stockUnitId) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(home: StockDetailPage(stockUnitId: stockUnitId)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('库存详情展示负库存提示与完整流水', (WidgetTester tester) async {
    final product = createProduct();
    stock.recordMovement(
      stockUnitId: stockUnitOf(product).stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      reason: '进货',

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    stock.recordMovement(
      stockUnitId: stockUnitOf(product).stockUnitId,
      direction: StockDirection.outbound,
      qty: 5,
      reason: '销售出库',
      reference: 'SO-1',

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await pumpDetailPage(tester, stockUnitOf(product).stockUnitId);

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('stock-detail-quantity')),
          )
          .data,
      '-3 瓶',
    );
    expect(
      find.byKey(const ValueKey<String>('stock-detail-negative')),
      findsOneWidget,
    );
    expect(find.text('库存流水'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('-5'), findsOneWidget);
    expect(find.text('原因：进货'), findsOneWidget);
    expect(find.text('原因：销售出库'), findsOneWidget);
    expect(find.text('单据：SO-1'), findsOneWidget);
  });

  testWidgets('详情页入库操作刷新当前库存与流水', (WidgetTester tester) async {
    final product = createProduct();
    stock.recordMovement(
      stockUnitId: stockUnitOf(product).stockUnitId,
      direction: StockDirection.outbound,
      qty: 3,

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await pumpDetailPage(tester, stockUnitOf(product).stockUnitId);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('stock-detail-quantity')),
          )
          .data,
      '-3 瓶',
    );

    await tester.tap(find.byKey(const ValueKey<String>('stock-in-button')));
    await tester.pumpAndSettle();
    expect(find.text('录入库存变动'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-qty-field')),
      '4',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('stock-submit-button')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('stock-detail-quantity')),
          )
          .data,
      '1 瓶',
    );
    expect(find.text('+4'), findsOneWidget);
  });

  testWidgets('详情页盘点操作按实盘数量调整库存', (WidgetTester tester) async {
    final product = createProduct();
    stock.recordMovement(
      stockUnitId: stockUnitOf(product).stockUnitId,
      direction: StockDirection.inbound,
      qty: 5,

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await pumpDetailPage(tester, stockUnitOf(product).stockUnitId);
    await tester.tap(find.byKey(const ValueKey<String>('stock-adjust-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-qty-field')),
      '3',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-authorizer-field')),
      '店长',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-pin-field')),
      '8888',
    );
    await tester.tap(find.byKey(const ValueKey<String>('stock-submit-button')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('stock-detail-quantity')),
          )
          .data,
      '3 瓶',
    );
    expect(find.text('盘点数量：3'), findsOneWidget);
    expect(find.text('-2'), findsOneWidget);
  });

  testWidgets('库存详情显示拆箱单列表', (WidgetTester tester) async {
    final product = createProduct();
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
    );
    stock.recordMovement(
      stockUnitId: source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    final record = stock.recordStockUnpack(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
      actualQty: 3,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
      note: '实点 3 瓶',
    );

    await pumpDetailPage(tester, target.stockUnitId);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(find.text('拆箱单'), findsOneWidget);
    expect(find.text('拆箱单号：${record.unpackId}'), findsOneWidget);
    expect(find.text('实点 N：3'), findsOneWidget);
    expect(find.text('操作人：店员'), findsOneWidget);
    expect(find.text('授权人：店长'), findsOneWidget);
    expect(find.text('备注：实点 3 瓶'), findsOneWidget);
  });
}
