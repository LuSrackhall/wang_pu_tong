import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/settings/domain/staff_role.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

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

  StockUnitRecord createProduct({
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

  StockUnitRecord stockUnitOf(StockUnitRecord product) {
    return product;
  }

  group('StockRepository 事件写入', () {
    test('入库写入 stock.moved 事件并增加投影库存', () {
      final product = createProduct();

      final record = stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 10,
        reason: '进货',
        reference: 'PO-1',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final events = store.eventsForDevice('device-test');
      final event = events.last;
      expect(event.type, 'stock.moved');
      expect(event.payload['movement_id'], record.movementId);
      expect(event.payload['stock_unit_id'], stockUnitOf(product).stockUnitId);
      expect(event.payload['direction'], 'in');
      expect(event.payload['qty'], 10);
      expect(event.payload['reason'], '进货');
      expect(event.payload['reference'], 'PO-1');
      expect(event.payload['operator_id'], '店员');
      expect(event.payload['authorized_by'], '店长');

      final item = stock.stockItem(stockUnitOf(product).stockUnitId)!;
      expect(item.quantity, 10);
      expect(record.delta, 10);
    });

    test('出库写入 stock.moved 事件并在库存内扣减', () {
      final product = createProduct();
      stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 3,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final record = stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.outbound,
        qty: 2,
        reason: '销售出库',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final events = store.eventsForDevice('device-test');
      expect(
        events.where((event) => event.type == 'stock.moved'),
        hasLength(2),
      );
      expect(events.last.payload['direction'], 'out');
      expect(events.last.payload['qty'], 2);

      final item = stock.stockItem(stockUnitOf(product).stockUnitId)!;
      expect(item.quantity, 1);
      expect(record.delta, -2);
    });

    test('出库会令库存 <0 时拒绝并提示先拆箱', () {
      final product = createProduct();
      stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 3,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      expect(
        () => stock.recordMovement(
          stockUnitId: stockUnitOf(product).stockUnitId,
          direction: StockDirection.outbound,
          qty: 5,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsA(
          predicate<ArgumentError>(
            (error) =>
                error.message.toString().contains('库存不足') &&
                error.message.toString().contains('先拆箱'),
          ),
        ),
      );
      expect(stock.stockItem(stockUnitOf(product).stockUnitId)!.quantity, 3);
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.moved'),
        hasLength(1),
      );
    });

    test('盘点按「实盘数量 − 当时库存」计算差额并可多次盘点', () {
      final product = createProduct();
      stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 10,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final first = stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.stocktake,
        qty: 7,
        reason: '月度盘点',

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(first.qty, 7);
      expect(first.delta, -3);
      expect(stock.stockItem(stockUnitOf(product).stockUnitId)!.quantity, 7);

      final second = stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.stocktake,
        qty: 9,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(second.delta, 2);
      expect(stock.stockItem(stockUnitOf(product).stockUnitId)!.quantity, 9);

      final unchanged = stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.stocktake,
        qty: 9,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(unchanged.delta, 0);
      expect(stock.stockItem(stockUnitOf(product).stockUnitId)!.quantity, 9);
      expect(
        stock.movementsFor(stockUnitOf(product).stockUnitId),
        hasLength(4),
      );
    });

    test('库存等于初始 + Σ(入库 − 出库 + 盘点差额)，且与流水一致', () {
      final cola = createProduct(sku: 'SKU-001', name: '可口可乐');
      final sprite = createProduct(sku: 'SKU-002', name: '雪碧');

      stock.recordMovement(
        stockUnitId: stockUnitOf(cola).stockUnitId,
        direction: StockDirection.inbound,
        qty: 10,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        stockUnitId: stockUnitOf(cola).stockUnitId,
        direction: StockDirection.outbound,
        qty: 3,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        stockUnitId: stockUnitOf(cola).stockUnitId,
        direction: StockDirection.stocktake,
        qty: 5,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        stockUnitId: stockUnitOf(sprite).stockUnitId,
        direction: StockDirection.inbound,
        qty: 4,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      stock.recordMovement(
        stockUnitId: stockUnitOf(sprite).stockUnitId,
        direction: StockDirection.outbound,
        qty: 4,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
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
      expect(spriteItem.quantity, 0);

      for (final item in items) {
        final num movementSum = stock
            .movementsFor(item.stockUnit.stockUnitId)
            .fold<num>(0, (sum, movement) => sum + movement.delta);
        expect(item.quantity, movementSum);
      }
    });

    test('未知商品与非法数量被拒绝且不写事件', () {
      final product = createProduct();

      expect(
        () => stock.recordMovement(
          stockUnitId: 'missing-stock-unit',
          direction: StockDirection.inbound,
          qty: 1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          stockUnitId: stockUnitOf(product).stockUnitId,
          direction: StockDirection.inbound,
          qty: 0,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          stockUnitId: stockUnitOf(product).stockUnitId,
          direction: StockDirection.outbound,
          qty: -1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordMovement(
          stockUnitId: stockUnitOf(product).stockUnitId,
          direction: StockDirection.stocktake,
          qty: -1,

          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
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
          stockUnitId: stockUnitOf(product).stockUnitId,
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
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 24,
        operatorId: '店员',
        authorizedBy: '',
      );
      stock.recordMovement(
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.outbound,
        qty: 1,
        operatorId: '店员',
        authorizedBy: '',
      );
      expect(stock.stockItem(stockUnitOf(product).stockUnitId)!.quantity, 23);
    });

    test('盘点必须填写授权人', () {
      final product = createProduct();
      expect(
        () => stock.recordMovement(
          stockUnitId: stockUnitOf(product).stockUnitId,
          direction: StockDirection.stocktake,
          qty: 5,
          operatorId: '店员',
          authorizedBy: '',
          authorizationCode: '8888',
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
        stockUnitId: stockUnitOf(product).stockUnitId,
        direction: StockDirection.inbound,
        qty: 1,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(record.reason, '入库');
      expect(record.reference, isEmpty);
    });
  });

  group('StockRepository 多条已有规格成组', () {
    test('createStockUnitGroup 单事务写同一 group_id 且不写拆箱配对', () {
      final a = createProduct(sku: 'SKU-A');
      final b = createProduct(sku: 'SKU-B');
      final c = createProduct(sku: 'SKU-C');

      final members = stock.createStockUnitGroup(<String>[
        a.stockUnitId,
        b.stockUnitId,
        c.stockUnitId,
      ]);

      expect(members, hasLength(3));
      expect(
        members.map((StockUnitRecord u) => u.groupId).toSet(),
        hasLength(1),
      );
      expect(members.first.groupId, isNotNull);
      expect(
        stock.listStockUnitsForGroup(members.first.groupId!),
        hasLength(3),
      );
      final joined = store
          .eventsForDevice('device-test')
          .where((e) => e.type == 'stock.unit.group.joined')
          .toList();
      expect(joined, hasLength(3));
      expect(joined.map((e) => e.payload['group_id']).toSet(), <Object?>{
        members.first.groupId,
      });
      expect(stock.listStockUnitPairs(), isEmpty);
    });

    test('createStockUnitGroup 拒绝单条、重复成员与已入组规格', () {
      final a = createProduct(sku: 'SKU-A');
      final b = createProduct(sku: 'SKU-B');
      final c = createProduct(sku: 'SKU-C');

      expect(
        () => stock.createStockUnitGroup(<String>[a.stockUnitId]),
        throwsA(isA<StockUnitGroupException>()),
      );
      expect(
        () =>
            stock.createStockUnitGroup(<String>[a.stockUnitId, a.stockUnitId]),
        throwsA(isA<StockUnitGroupException>()),
      );
      stock.createStockUnitGroup(<String>[a.stockUnitId, b.stockUnitId]);
      expect(
        () => stock.createStockUnitGroup(<String>[
          a.stockUnitId,
          b.stockUnitId,
          c.stockUnitId,
        ]),
        throwsA(isA<StockUnitGroupException>()),
      );
      expect(c.groupId, isNull);
    });
  });

  group('StockRepository 一货多码与可拆配对', () {
    test('同 product 多条 StockUnitRecord + StockUnitPairRecord 可用', () {
      final product = createProduct();
      final box = stock.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOX',
        unit: '箱',
        priceCents: 3500,
      );
      final bottle = stock.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOTTLE',
        unit: '瓶',
        priceCents: 350,
      );

      expect(stock.listStockUnits(productId: product.productId), hasLength(3));
      expect(
        stock.findStockUnitsByBarcode('BC-BOX').single.stockUnitId,
        box.stockUnitId,
      );
      expect(
        stock.findStockUnitsByBarcode('BC-BOTTLE').single.stockUnitId,
        bottle.stockUnitId,
      );

      final pair = stock.createStockUnitPair(
        sourceStockUnitId: box.stockUnitId,
        targetStockUnitId: bottle.stockUnitId,
        operatorId: '店员',
      );
      expect(pair.active, isTrue);
      expect(pair.sourceStockUnitId, box.stockUnitId);
      expect(pair.targetStockUnitId, bottle.stockUnitId);
      expect(
        stock.listStockUnitPairs(productId: product.productId),
        hasLength(1),
      );
      expect(
        stock.hasActiveStockUnitPair(box.stockUnitId, bottle.stockUnitId),
        isTrue,
      );
      expect(
        store.eventsForDevice('device-test').last.type,
        'stock.unit.pair.created',
      );

      final removed = stock.removeStockUnitPair(
        pairId: pair.pairId,
        reason: '取消配对',
      );
      expect(removed.active, isFalse);
      expect(
        stock.hasActiveStockUnitPair(box.stockUnitId, bottle.stockUnitId),
        isFalse,
      );
    });

    test('跨商品配对不允许', () {
      final first = createProduct(sku: 'SKU-001', name: '可口可乐');
      final second = createProduct(sku: 'SKU-002', name: '雪碧');
      final firstUnit = stock.createStockUnit(
        productId: first.productId,
        barcode: 'BC-1',
        unit: '瓶',
        priceCents: 350,
      );
      final secondUnit = stock.createStockUnit(
        productId: second.productId,
        barcode: 'BC-2',
        unit: '瓶',
        priceCents: 350,
      );

      expect(
        () => stock.createStockUnitPair(
          sourceStockUnitId: firstUnit.stockUnitId,
          targetStockUnitId: secondUnit.stockUnitId,
        ),
        throwsA(isA<StockUnitPairException>()),
      );
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.unit.pair.created'),
        isEmpty,
      );
    });

    test('同源与重复配对不允许', () {
      final product = createProduct();
      final box = stock.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOX',
        unit: '箱',
        priceCents: 3500,
      );
      final bottle = stock.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOTTLE',
        unit: '瓶',
        priceCents: 350,
      );

      expect(
        () => stock.createStockUnitPair(
          sourceStockUnitId: box.stockUnitId,
          targetStockUnitId: box.stockUnitId,
        ),
        throwsA(isA<StockUnitPairException>()),
      );

      stock.createStockUnitPair(
        sourceStockUnitId: box.stockUnitId,
        targetStockUnitId: bottle.stockUnitId,
        operatorId: '店员',
      );
      expect(
        () => stock.createStockUnitPair(
          sourceStockUnitId: box.stockUnitId,
          targetStockUnitId: bottle.stockUnitId,
        ),
        throwsA(isA<StockUnitPairException>()),
      );
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.unit.pair.created'),
        hasLength(1),
      );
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
      final firstStockUnit = firstProducts
          .listStockUnits()
          .where((StockUnitRecord unit) => unit.productId == product.productId)
          .single;
      firstStock.recordMovement(
        stockUnitId: firstStockUnit.stockUnitId,
        direction: StockDirection.inbound,
        qty: 6,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      firstStock.recordMovement(
        stockUnitId: firstStockUnit.stockUnitId,
        direction: StockDirection.outbound,
        qty: 2,

        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      firstDatabase.dispose();

      final secondDatabase = openLedgerDatabase(path);
      final secondStore = SqliteEventStore(secondDatabase);
      final secondStock = StockRepository.open(secondStore);
      final item = secondStock.stockItem(firstStockUnit.stockUnitId)!;
      expect(item.quantity, 4);
      expect(
        secondStock.movementsFor(firstStockUnit.stockUnitId),
        hasLength(2),
      );
      secondDatabase.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  group('StockRepository 拆箱单', () {
    ({StockUnitRecord source, StockUnitRecord target}) createPair() {
      final product = createProduct(sku: 'SKU-BOX', name: '可口可乐');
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

    test('recordStockUnpack 写 stock.unpacked 原子事件并结算库存', () {
      final pair = createPair();

      final record = stock.recordStockUnpack(
        sourceStockUnitId: pair.source.stockUnitId,
        targetStockUnitId: pair.target.stockUnitId,
        actualQty: 5,
        operatorId: '店员',
        note: '实点 5 瓶',
      );

      final event = store.eventsForDevice('device-test').last;
      expect(event.type, 'stock.unpacked');
      expect(event.payload['unpack_id'], record.unpackId);
      expect(event.payload['source_stock_unit_id'], pair.source.stockUnitId);
      expect(event.payload['target_stock_unit_id'], pair.target.stockUnitId);
      expect(event.payload['actual_qty'], 5);
      expect(event.payload['operator_id'], '店员');
      expect(event.payload['authorized_by'], '');
      expect(event.payload['note'], '实点 5 瓶');
      expect(
        store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'stock.moved'),
        hasLength(1),
      );
      expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
      expect(stock.stockItem(pair.target.stockUnitId)!.quantity, 5);
      expect(record.sourceStockUnitId, pair.source.stockUnitId);
      expect(record.targetStockUnitId, pair.target.stockUnitId);
      expect(record.actualQty, 5);
      expect(stock.stockUnpacksFor(pair.source.stockUnitId), hasLength(1));
    });

    test('recordStockUnpack 校验实点 ≥0、0 必填 note、配对与库存前置', () {
      final pair = createPair();

      expect(
        () => stock.recordStockUnpack(
          sourceStockUnitId: pair.source.stockUnitId,
          targetStockUnitId: pair.target.stockUnitId,
          actualQty: -1,
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsArgumentError,
      );
      expect(
        () => stock.recordStockUnpack(
          sourceStockUnitId: pair.source.stockUnitId,
          targetStockUnitId: pair.target.stockUnitId,
          actualQty: 0,
          operatorId: '店员',
        ),
        throwsArgumentError,
      );

      stock.recordStockUnpack(
        sourceStockUnitId: pair.source.stockUnitId,
        targetStockUnitId: pair.target.stockUnitId,
        actualQty: 2,
        operatorId: '店员',
      );
      expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
      stock.recordStockUnpack(
        sourceStockUnitId: pair.source.stockUnitId,
        targetStockUnitId: pair.target.stockUnitId,
        actualQty: 1,
        operatorId: '店员',
      );
      expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 0);
      expect(
        () => stock.recordStockUnpack(
          sourceStockUnitId: pair.source.stockUnitId,
          targetStockUnitId: pair.target.stockUnitId,
          actualQty: 1,
          operatorId: '店员',
        ),
        throwsArgumentError,
      );
    });

    test('recordStockUnpack 只要求操作人，不要求授权人、管理授权码', () {
      final pair = createPair();

      expect(
        () => stock.recordStockUnpack(
          sourceStockUnitId: pair.source.stockUnitId,
          targetStockUnitId: pair.target.stockUnitId,
          actualQty: 1,
          operatorId: ' ',
        ),
        throwsArgumentError,
      );
      final StockUnpackRecord record = stock.recordStockUnpack(
        sourceStockUnitId: pair.source.stockUnitId,
        targetStockUnitId: pair.target.stockUnitId,
        actualQty: 1,
        operatorId: '店员',
      );
      expect(record.operatorId, '店员');
      expect(record.authorizedBy, '');
      expect(stock.stockUnpacksFor(pair.source.stockUnitId), hasLength(1));
    });

    test('店员角色可用日常拆箱，只留操作人', () {
      final pair = createPair();
      CheckoutPermissions(store).setStaffRole(StaffRole.clerk);

      final StockUnpackRecord record = stock.recordStockUnpack(
        sourceStockUnitId: pair.source.stockUnitId,
        targetStockUnitId: pair.target.stockUnitId,
        actualQty: 1,
        operatorId: '店员',
      );

      expect(record.operatorId, '店员');
      expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
    });

    test('并发：两连接同拆同箱只一笔成功、无超扣负库存', () async {
      final directory = await Directory.systemTemp.createTemp(
        'wpt-stock-concurrency-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/ledger.db';
      final databaseA = openLedgerDatabase(path);
      addTearDown(databaseA.dispose);
      final storeA = SqliteEventStore(databaseA);
      storeA.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
      final productsA = ProductRepository(
        eventStore: storeA,
        projectionStore: SqliteProjectionStore(storeA),
        storeId: 'store-test',
        deviceId: 'device-a',
      );
      final stockA = StockRepository(
        eventStore: storeA,
        projectionStore: SqliteProjectionStore(storeA),
        storeId: 'store-test',
        deviceId: 'device-a',
      );
      final product = productsA.createProduct(
        sku: 'SKU-BOX',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final source = stockA.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOX',
        unit: '箱',
        priceCents: 3500,
      );
      final target = stockA.createStockUnit(
        productId: product.productId,
        barcode: 'BC-BOTTLE',
        unit: '瓶',
        priceCents: 350,
      );
      stockA.createStockUnitPair(
        sourceStockUnitId: source.stockUnitId,
        targetStockUnitId: target.stockUnitId,
        operatorId: '店员',
      );
      stockA.recordMovement(
        stockUnitId: source.stockUnitId,
        direction: StockDirection.inbound,
        qty: 1,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final databaseB = openLedgerDatabase(path);
      addTearDown(databaseB.dispose);
      final storeB = SqliteEventStore(databaseB);
      final stockB = StockRepository(
        eventStore: storeB,
        projectionStore: SqliteProjectionStore(storeB),
        storeId: 'store-test',
        deviceId: 'device-b',
      );

      stockA.recordStockUnpack(
        sourceStockUnitId: source.stockUnitId,
        targetStockUnitId: target.stockUnitId,
        actualQty: 3,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(stockA.stockItem(source.stockUnitId)!.quantity, 0);
      expect(stockA.stockItem(target.stockUnitId)!.quantity, 3);

      expect(
        () => stockB.recordStockUnpack(
          sourceStockUnitId: source.stockUnitId,
          targetStockUnitId: target.stockUnitId,
          actualQty: 3,
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsA(
          predicate<ArgumentError>(
            (error) => error.message.toString().contains('库存不足'),
          ),
        ),
      );
      expect(stockA.stockItem(source.stockUnitId)!.quantity, 0);
      expect(stockA.stockItem(target.stockUnitId)!.quantity, 3);
      expect(stockA.listStockUnpacks(), hasLength(1));
    });
  });

  group('StockRepository 进货单与成本核算', () {
    test('recordPurchase 写 purchase.received 并让每行库存单位 +qty', () {
      final product = createProduct();
      final unit = stockUnitOf(product);
      final record = stock.recordPurchase(
        lines: <PurchaseLine>[
          PurchaseLine(stockUnitId: unit.stockUnitId, qty: 12),
        ],
        totalPaidCents: 12000,
        note: '首批进货',
        operatorId: '店员',
        authorizedBy: '店长',
      );

      expect(record.purchaseId, isNotEmpty);
      expect(record.totalPaidCents, 12000);
      expect(record.note, '首批进货');
      expect(stock.stockItem(unit.stockUnitId)!.quantity, 12);
      final events = store.eventsForDevice('device-test');
      expect(events.last.type, 'purchase.received');
      expect(events.last.payload['total_paid_cents'], 12000);
      expect(events.last.payload['lines'], <Object?>[
        <String, Object?>{'stock_unit_id': unit.stockUnitId, 'qty': 12},
      ]);
      expect(stock.listPurchases(), hasLength(1));
    });

    test('recordPurchase 的 total_paid_cents 可选（缺省 null）', () {
      final product = createProduct();
      final unit = stockUnitOf(product);
      final record = stock.recordPurchase(
        lines: <PurchaseLine>[
          PurchaseLine(stockUnitId: unit.stockUnitId, qty: 5),
        ],
        operatorId: '店员',
        authorizedBy: '店长',
      );

      expect(record.totalPaidCents, isNull);
      expect(stock.stockItem(unit.stockUnitId)!.quantity, 5);
    });

    test('cost_accounting_enabled 默认 false，store.settings_updated 控制开关', () {
      expect(stock.costAccountingEnabled, isFalse);
      stock.setCostAccountingEnabled(true);
      expect(stock.costAccountingEnabled, isTrue);
      final event = store.eventsForDevice('device-test').last;
      expect(event.type, 'store.settings_updated');
      expect(event.payload['key'], 'cost_accounting_enabled');
      expect(event.payload['value'], isTrue);
      stock.setCostAccountingEnabled(false);
      expect(stock.costAccountingEnabled, isFalse);
    });

    test('costAccountingSummary 只读汇总 total_paid_cents 与按库存单位简单平均', () {
      final product = createProduct();
      final unit = stockUnitOf(product);
      stock.recordPurchase(
        lines: <PurchaseLine>[
          PurchaseLine(stockUnitId: unit.stockUnitId, qty: 10),
        ],
        totalPaidCents: 10000,
        operatorId: '店员',
        authorizedBy: '店长',
      );
      stock.recordPurchase(
        lines: <PurchaseLine>[
          PurchaseLine(stockUnitId: unit.stockUnitId, qty: 20),
        ],
        totalPaidCents: 20000,
        operatorId: '店员',
        authorizedBy: '店长',
      );

      final summary = stock.costAccountingSummary();
      expect(summary.totalPaidCents, 30000);
      expect(summary.rows, hasLength(1));
      expect(summary.rows.single.totalQty, 30);
      expect(summary.rows.single.averageCents, 1000.0);
      expect(stock.stockItem(unit.stockUnitId)!.quantity, 30);
    });
  });
}
