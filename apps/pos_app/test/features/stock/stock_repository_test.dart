import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository products;
  late StockRepository stock;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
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

  ProductRecord createProduct({
    String sku = 'SKU-001',
    String name = '可口可乐',
    String unit = '瓶',
  }) {
    return products.createProduct(
      sku: sku,
      name: name,
      category: '饮料',
      unit: unit,
      initialPrice: Money.fromYuan(3.5),
    );
  }

  group('StockRepository 事件写入', () {
    test('入库写入 stock.moved 事件并增加投影库存', () {
      final product = createProduct();

      final record = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,
        reason: '进货',
        reference: 'PO-1',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );

      final events = store.eventsForDevice('device-test');
      final event = events.last;
      expect(event.type, 'stock.moved');
      expect(event.payload['movement_id'], record.movementId);
      expect(event.payload['product_id'], product.productId);
      expect(event.payload['direction'], 'in');
      expect(event.payload['qty'], 10);
      expect(event.payload['reason'], '进货');
      expect(event.payload['reference'], 'PO-1');
      expect(event.payload['operator_id'], '店员');
      expect(event.payload['authorized_by'], '店长');

      final item = stock.stockItem(product.productId)!;
      expect(item.quantity, 10);
      expect(item.isNegative, isFalse);
      expect(record.delta, 10);
    });

    test('出库写入 stock.moved 事件并允许负库存', () {
      final product = createProduct();
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 3,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );

      final record = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 5,
        reason: '销售出库',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );

      final events = store.eventsForDevice('device-test');
      expect(
        events.where((event) => event.type == 'stock.moved'),
        hasLength(2),
      );
      expect(events.last.payload['direction'], 'out');
      expect(events.last.payload['qty'], 5);

      final item = stock.stockItem(product.productId)!;
      expect(item.quantity, -2);
      expect(item.isNegative, isTrue);
      expect(record.delta, -5);

      final movements = stock.movementsFor(product.productId);
      expect(movements, hasLength(2));
      expect(movements.first.direction, 'in');
      expect(movements.last.direction, 'out');
      expect(movements.last.reason, '销售出库');
    });

    test('盘点按「实盘数量 − 当时库存」计算差额并可多次盘点', () {
      final product = createProduct();
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 10,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );

      final first = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.stocktake,
        qty: 7,
        reason: '月度盘点',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      expect(first.qty, 7);
      expect(first.delta, -3);
      expect(stock.stockItem(product.productId)!.quantity, 7);

      final second = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.stocktake,
        qty: 9,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      expect(second.delta, 2);
      expect(stock.stockItem(product.productId)!.quantity, 9);

      final unchanged = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.stocktake,
        qty: 9,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      expect(unchanged.delta, 0);
      expect(stock.stockItem(product.productId)!.quantity, 9);
      expect(stock.movementsFor(product.productId), hasLength(4));
    });

    test('库存等于初始 + Σ(入库 − 出库 + 盘点差额)，且与流水一致', () {
      final cola = createProduct(sku: 'SKU-001', name: '可口可乐');
      final sprite = createProduct(sku: 'SKU-002', name: '雪碧');

      stock.recordMovement(
        productId: cola.productId,
        direction: StockDirection.inbound,
        qty: 10,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      stock.recordMovement(
        productId: cola.productId,
        direction: StockDirection.outbound,
        qty: 3,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      stock.recordMovement(
        productId: cola.productId,
        direction: StockDirection.stocktake,
        qty: 5,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      stock.recordMovement(
        productId: sprite.productId,
        direction: StockDirection.outbound,
        qty: 4,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );

      final items = stock.listStockItems();
      expect(items, hasLength(2));
      final colaItem = items.singleWhere(
        (item) => item.product.productId == cola.productId,
      );
      final spriteItem = items.singleWhere(
        (item) => item.product.productId == sprite.productId,
      );
      expect(colaItem.quantity, 5);
      expect(spriteItem.quantity, -4);

      for (final item in items) {
        final num movementSum = stock
            .movementsFor(item.product.productId)
            .fold<num>(0, (sum, movement) => sum + movement.delta);
        expect(item.quantity, movementSum);
      }
    });

    test('未知商品与非法数量被拒绝且不写事件', () {
      final product = createProduct();

      expect(
        () => stock.recordMovement(
          productId: 'missing-product',
          direction: StockDirection.inbound,
          qty: 1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: CheckoutPermissions.defaultManagerPin,
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.inbound,
          qty: 0,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: CheckoutPermissions.defaultManagerPin,
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.outbound,
          qty: -1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: CheckoutPermissions.defaultManagerPin,
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.stocktake,
          qty: -1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: CheckoutPermissions.defaultManagerPin,
        ),
        throwsArgumentError,
      );

      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.moved'),
        isEmpty,
      );
    });

    test('盘点授权码错误时拒绝操作且不写事件', () {
      final product = createProduct();
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.stocktake,
          qty: 1,
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '0000',
        ),
        throwsA(isA<StockPermissionException>()),
      );
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.moved'),
        isEmpty,
      );
    });

    test('入库、出库不填管理授权码也可记账', () {
      final product = createProduct();
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 24,
        operatorId: '店员',
        authorizedBy: '',
      );
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 1,
        operatorId: '店员',
        authorizedBy: '',
      );
      expect(stock.stockItem(product.productId)!.quantity, 23);
    });

    test('盘点必须填写授权人', () {
      final product = createProduct();
      expect(
        () => stock.recordMovement(
          productId: product.productId,
          direction: StockDirection.stocktake,
          qty: 5,
          operatorId: '店员',
          authorizedBy: '',
          authorizationCode: CheckoutPermissions.defaultManagerPin,
        ),
        throwsArgumentError,
      );
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.moved'),
        isEmpty,
      );
    });

    test('未填写原因时使用方向名称作为默认原因', () {
      final product = createProduct();
      final record = stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 1,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      expect(record.reason, '入库');
      expect(record.reference, isEmpty);
    });
  });

  test('库存数据在重新打开同一 SQLite 账本后恢复', () async {
    final directory = await Directory.systemTemp.createTemp('wpt-stock-test');
    final path = '${directory.path}/ledger.db';
    try {
      final firstDatabase = openLedgerDatabase(path);
      final firstStore = SqliteEventStore(firstDatabase);
      final firstProducts = ProductRepository(
        eventStore: firstStore,
        projectionStore: SqliteProjectionStore(firstStore),
        storeId: 'store-test',
        deviceId: 'device-test',
      );
      final product = firstProducts.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final firstStock = StockRepository(
        eventStore: firstStore,
        projectionStore: SqliteProjectionStore(firstStore),
        storeId: 'store-test',
        deviceId: 'device-test',
      );
      firstStock.recordMovement(
        productId: product.productId,
        direction: StockDirection.inbound,
        qty: 6,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      firstStock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: 2,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: CheckoutPermissions.defaultManagerPin,
      );
      firstDatabase.dispose();

      final secondDatabase = openLedgerDatabase(path);
      final secondStore = SqliteEventStore(secondDatabase);
      final secondStock = StockRepository.open(secondStore);
      final item = secondStock.stockItem(product.productId)!;
      expect(item.quantity, 4);
      expect(secondStock.movementsFor(product.productId), hasLength(2));
      secondDatabase.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
