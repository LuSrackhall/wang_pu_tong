import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/stock_formatters.dart';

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

  tearDown(() => store.database.dispose());

  ProductRecord createCigarette() {
    return products.createProductWithPackaging(
      name: '中华',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: const <String>['6901'],
        ),
        PackagingFormDraft(
          name: '盒',
          initialPrice: Money.fromYuan(70),
          barcodes: const <String>['6902'],
          parentIndex: 0,
          qty: 10,
        ),
        PackagingFormDraft(
          name: '支',
          initialPrice: Money.fromYuan(3.5),
          barcodes: const <String>['6903'],
          parentIndex: 1,
          qty: 20,
        ),
      ],
    );
  }

  PackagingFormRecord formNamed(ProductRecord product, String name) => products
      .packagingForms(product.productId)
      .firstWhere((PackagingFormRecord form) => form.name == name);

  group('W3 库存：按包装形态录入与折算', () {
    test('入库 10 条：leaf_qty_snapshot=200、leaf_qty=2000、delta=+2000，写五快照', () {
      final product = createCigarette();
      final tiao = formNamed(product, '条');

      final record = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      expect(record.qty, 10);
      expect(record.delta, 2000);
      expect(record.leafQtySnapshot, 200);
      expect(record.leafQty, 2000);
      expect(record.formId, tiao.formId);
      expect(record.formNameSnapshot, '条');
      expect(record.formPathSnapshot, <String>['条']);

      final event = store
          .eventsForDevice('device-test')
          .lastWhere((LedgerEvent e) => e.type == 'stock.moved');
      expect(event.payload['form_id'], tiao.formId);
      expect(event.payload['form_name_snapshot'], '条');
      expect(event.payload['form_path_snapshot'], <String>['条']);
      expect(event.payload['leaf_qty_snapshot'], 200);
      expect(event.payload['leaf_qty'], 2000);

      expect(stock.stockItem(product.productId)!.quantity, 2000);
    });

    test('原话全流程：入库 10 条→卖 1 支→卖 1 盒→卖 1 条，库存与混合展示全对', () {
      final product = createCigarette();
      final tiao = formNamed(product, '条');
      final box = formNamed(product, '盒');
      final branch = formNamed(product, '支');

      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(stock.stockItem(product.productId)!.quantity, 2000);

      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: branch.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(stock.stockItem(product.productId)!.quantity, 1999);

      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: box.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(stock.stockItem(product.productId)!.quantity, 1979);

      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      final item = stock.stockItem(product.productId)!;
      expect(item.quantity, 1779);
      expect(formatPackagingBreakdown(item.breakdown), '8 条 8 盒 19 支');

      final records = stock.movementsFor(product.productId);
      expect(records.map((r) => r.delta).toList(), <num>[2000, -1, -20, -200]);
      expect(records[1].formNameSnapshot, '支');
      expect(records[2].formNameSnapshot, '盒');
      expect(records[3].formNameSnapshot, '条');
      expect(records[3].leafQtySnapshot, 200);
      expect(records[3].leafQty, 200);
    });

    test('混合多形态盘点：9 条 3 盒 5 支 = 1865，delta=+86，只写 leaf_qty', () {
      final product = createCigarette();
      final tiao = formNamed(product, '条');
      final box = formNamed(product, '盒');
      final branch = formNamed(product, '支');

      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: branch.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: box.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final record = stock.recordStocktake(
        productId: product.productId,
        entries: <StockMovementLine>[
          StockMovementLine(formId: tiao.formId, qty: 9),
          StockMovementLine(formId: box.formId, qty: 3),
          StockMovementLine(formId: branch.formId, qty: 5),
        ],
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      expect(record.direction, 'adjust');
      expect(record.qty, 1865);
      expect(record.delta, 86);
      expect(record.leafQty, 1865);
      expect(record.formId, isNull);
      expect(record.leafQtySnapshot, isNull);
      expect(stock.stockItem(product.productId)!.quantity, 1865);
      expect(
        formatPackagingBreakdown(stock.stockItem(product.productId)!.breakdown),
        '9 条 3 盒 5 支',
      );
    });

    test('单形态盘点写 form 快照五字段：qty 是该形态实盘数', () {
      final product = createCigarette();
      final tiao = formNamed(product, '条');
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final record = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.stocktake,
        qty: 9,
        formId: tiao.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(record.qty, 9);
      expect(record.leafQtySnapshot, 200);
      expect(record.leafQty, 1800);
      expect(record.delta, -200);
      expect(record.formNameSnapshot, '条');
      expect(stock.stockItem(product.productId)!.quantity, 1800);
    });

    test('负库存沿用：出库可低于 0 且 isNegative', () {
      final product = createCigarette();
      final branch = formNamed(product, '支');
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 3,
        formId: branch.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      final item = stock.stockItem(product.productId)!;
      expect(item.quantity, -3);
      expect(item.isNegative, isTrue);
      expect(item.breakdown, isEmpty);
    });

    test('多形态商品未指定 formId 时拒绝，不能猜', () {
      final product = createCigarette();
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.inbound,
          qty: 1,
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsArgumentError,
      );
    });
  });
}
