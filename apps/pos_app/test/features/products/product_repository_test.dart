import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

ProductRepository _repositoryFor(SqliteEventStore store) {
  return ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

void main() {
  group('ProductRepository 事件写入', () {
    test('商品建档写入 product.created 事件并更新投影', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(2));
      expect(events.first.type, 'product.created');
      expect(events.first.payload['product_id'], product.productId);
      expect(events.first.payload['sku'], 'SKU-001');
      expect(events.first.payload['name'], '可口可乐');
      expect(events.first.payload['initial_price'], 3.5);

      final unitEvent = events.last;
      expect(unitEvent.type, 'stock.unit.created');
      expect(unitEvent.payload['product_id'], product.productId);
      expect(unitEvent.payload['barcode'], 'SKU-001');
      expect(unitEvent.payload['unit'], '瓶');
      expect(unitEvent.payload['price_cents'], 350);
      expect(unitEvent.payload['operator_id'], '');
      final StockUnitRecord stockUnit = repository.stockUnit(
        unitEvent.payload['stock_unit_id']! as String,
      )!;
      expect(stockUnit.productId, product.productId);
      expect(stockUnit.priceCents, 350);

      final listed = repository.listProducts().single;
      expect(listed.productId, product.productId);
      expect(listed.currentPrice, Money.fromYuan(3.5));
      expect(listed.active, isTrue);
    });

    test('商品建档带初始库存时追加 stock.moved 期初库存事件并计入投影', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
        initialStock: 12,
      );

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(3));
      expect(events[0].type, 'product.created');
      expect(events[1].type, 'stock.unit.created');
      final moved = events.last;
      expect(moved.type, 'stock.moved');
      final String stockUnitId = events[1].payload['stock_unit_id']! as String;
      expect(moved.payload['stock_unit_id'], stockUnitId);
      expect(moved.payload['direction'], 'in');
      expect(moved.payload['qty'], 12);
      expect(moved.payload['delta'], 12);
      expect(moved.payload['reason'], '期初库存');

      final projection = SqliteProjectionStore(store).restore();
      expect(projection.inventory.stockFor(stockUnitId), 12);
      expect(repository.stockUnit(stockUnitId)!.productId, product.productId);
    });

    test('初始库存为 0 时不写 stock.moved 事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      expect(
        store.eventsForDevice('device-test').map((event) => event.type),
        <String>['product.created', 'stock.unit.created'],
      );
    });

    test('初始库存为负数时拒绝建档', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      expect(
        () => repository.createProduct(
          sku: 'SKU-001',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(3.5),
          initialStock: -1,
        ),
        throwsArgumentError,
      );
      expect(store.eventsForDevice('device-test'), isEmpty);
    });

    test(
      'createProduct 三事件按 product.created → stock.unit.created → stock.moved 追加',
      () {
        final store = SqliteEventStore(openInMemoryLedgerDatabase());
        final repository = _repositoryFor(store);

        final product = repository.createProduct(
          sku: 'SKU-001',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(3.5),
          initialStock: 12,
        );

        final events = store.eventsForDevice('device-test');
        expect(events.map((event) => event.type).toList(), <String>[
          'product.created',
          'stock.unit.created',
          'stock.moved',
        ]);
        final stockUnit = repository.stockUnit(
          events[1].payload['stock_unit_id']! as String,
        )!;
        expect(stockUnit.productId, product.productId);
        expect(stockUnit.priceCents, product.currentPrice.cents);
        expect(stockUnit.barcode, 'SKU-001');
        expect(stockUnit.unit, '瓶');
        expect(events[2].payload['stock_unit_id'], stockUnit.stockUnitId);
        expect(repository.stockForStockUnit(stockUnit.stockUnitId), 12);
      },
    );

    test(
      'createProduct 的 (barcode, unit) 已占用时抛 StockUnitConflictException',
      () {
        final store = SqliteEventStore(openInMemoryLedgerDatabase());
        final repository = _repositoryFor(store);
        final ProductRecord first = repository.createProduct(
          sku: 'SKU-001',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(3.5),
        );
        final StockRepository stock = StockRepository(
          eventStore: store,
          projectionStore: SqliteProjectionStore(store),
          storeId: 'store-test',
          deviceId: 'device-test',
          clock: () => DateTime.utc(2026, 1, 2, 3, 4),
        );
        stock.createStockUnit(
          productId: first.productId,
          barcode: '6900000000012',
          unit: '瓶',
          priceCents: 350,
        );

        expect(
          () => repository.createProduct(
            sku: '6900000000012',
            name: '另一个商品',
            category: '饮料',
            unit: '瓶',
            initialPrice: Money.fromYuan(5),
          ),
          throwsA(isA<StockUnitConflictException>()),
        );
        expect(store.count(), 3);
        expect(repository.listProducts(), hasLength(1));
      },
    );

    test('商品编辑写入 product.updated 事件并保留旧值', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      repository.updateProduct(
        productId: product.productId,
        sku: 'SKU-001',
        name: '可口可乐 500ml',
        category: '碳酸饮料',
        unit: '瓶',
      );

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(3));
      final updated = events.last;
      expect(updated.type, 'product.updated');
      expect(updated.payload['product_id'], product.productId);

      final changedFields = updated.payload['changed_fields'] as List<Object?>;
      expect(
        changedFields.any(
          (Object? item) => item is Map && item['name'] == '可口可乐 500ml',
        ),
        isTrue,
      );
      expect(
        changedFields.any(
          (Object? item) => item is Map && item['category'] == '碳酸饮料',
        ),
        isTrue,
      );
      final oldValues = updated.payload['old_values'] as Map;
      expect(oldValues['name'], '可口可乐');
      expect(oldValues['category'], '饮料');

      final listed = repository.listProducts().single;
      expect(listed.name, '可口可乐 500ml');
      expect(listed.category, '碳酸饮料');
    });

    test('商品停用写入 product.updated 事件且投影 active=false', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      repository.setActive(product.productId, false);

      final updated = store.eventsForDevice('device-test').last;
      expect(updated.type, 'product.updated');
      final changedFields = updated.payload['changed_fields'] as List<Object?>;
      expect(
        changedFields.any(
          (Object? item) => item is Map && item['active'] == false,
        ),
        isTrue,
      );
      final oldValues = updated.payload['old_values'] as Map;
      expect(oldValues['active'], isTrue);
      expect(repository.listProducts().single.active, isFalse);
    });

    test('改价写入 price.changed 事件，保留旧价、新价与操作人', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      repository.changePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(4.0),
        operatorId: '王五',
        effectiveAt: DateTime.utc(2026, 1, 2, 3, 4),
      );

      final event = store.eventsForDevice('device-test').last;
      expect(event.type, 'price.changed');
      expect(event.payload['product_id'], product.productId);
      expect(event.payload['old_price'], 3.5);
      expect(event.payload['new_price'], 4.0);
      expect(event.payload['operator_id'], '王五');
      expect(event.payload['effective_at'], '2026-01-02T03:04:00.000Z');

      final history = repository.priceHistory(product.productId);
      expect(history, hasLength(1));
      expect(history.single.oldPrice, Money.fromYuan(3.5));
      expect(history.single.newPrice, Money.fromYuan(4.0));
      expect(history.single.operatorId, '王五');

      expect(
        repository.listProducts().single.currentPrice,
        Money.fromYuan(4.0),
      );
    });

    test('多次改价保留完整价格历史', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      repository.changePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(4.0),
        operatorId: '张三',
      );
      repository.changePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(5.0),
        operatorId: '李四',
      );

      final history = repository.priceHistory(product.productId);
      expect(history, hasLength(2));
      expect(history[0].oldPrice, Money.fromYuan(3.5));
      expect(history[0].newPrice, Money.fromYuan(4.0));
      expect(history[0].operatorId, '张三');
      expect(history[1].oldPrice, Money.fromYuan(4.0));
      expect(history[1].newPrice, Money.fromYuan(5.0));
      expect(history[1].operatorId, '李四');
      expect(
        repository.listProducts().single.currentPrice,
        Money.fromYuan(5.0),
      );
    });

    test('所有变更事件按序追加且不修改历史', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      repository.updateProduct(
        productId: product.productId,
        sku: 'SKU-001',
        name: '可口可乐 500ml',
        category: '饮料',
        unit: '瓶',
      );
      repository.setActive(product.productId, false);
      repository.changePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(4.0),
        operatorId: '王五',
      );

      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type).toList(), <String>[
        'product.created',
        'stock.unit.created',
        'product.updated',
        'product.updated',
        'price.changed',
      ]);
      expect(events.map((event) => event.seq).toList(), <int>[1, 2, 3, 4, 5]);
      expect(events.map((event) => event.eventId).toSet(), hasLength(5));
    });

    test('重启后从同一 SQLite 账本恢复商品与价格历史', () {
      final directory = Directory.systemTemp.createTempSync('wpt-products-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final databasePath = '${directory.path}/ledger.db';

      final firstStore = SqliteEventStore(openLedgerDatabase(databasePath));
      final firstRepository = ProductRepository.open(firstStore);
      final product = firstRepository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      firstRepository.changePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(4.0),
        operatorId: '王五',
      );
      firstStore.database.dispose();

      final secondStore = SqliteEventStore(openLedgerDatabase(databasePath));
      addTearDown(secondStore.database.dispose);
      final secondRepository = ProductRepository.open(secondStore);

      final restored = secondRepository.listProducts().single;
      expect(restored.productId, product.productId);
      expect(restored.name, '可口可乐');
      expect(restored.currentPrice, Money.fromYuan(4.0));

      final history = secondRepository.priceHistory(product.productId);
      expect(history, hasLength(1));
      expect(history.single.oldPrice, Money.fromYuan(3.5));
      expect(history.single.newPrice, Money.fromYuan(4.0));
      expect(history.single.operatorId, '王五');
      expect(secondStore.count(), 3);
    });

    test('非法输入被拒绝且不写入事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      expect(
        () => repository.createProduct(
          sku: ' ',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(3.5),
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.createProduct(
          sku: 'SKU-001',
          name: '',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(3.5),
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.createProduct(
          sku: 'SKU-001',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(-1),
        ),
        throwsArgumentError,
      );
      expect(store.count(), 0);

      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      expect(
        () => repository.changePrice(
          productId: product.productId,
          newPrice: Money.fromYuan(3.5),
          operatorId: '王五',
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.changePrice(
          productId: product.productId,
          newPrice: Money.fromYuan(4.0),
          operatorId: ' ',
        ),
        throwsArgumentError,
      );
      expect(store.count(), 2);
    });
  });

  group('ProductRepository SKU 唯一性', () {
    test('重复 SKU 创建被拒绝且不写入事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      repository.createProduct(
        sku: 'DUP-1',
        name: 'Z 商品',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );

      expect(
        () => repository.createProduct(
          sku: ' DUP-1 ',
          name: 'A 商品',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(12),
        ),
        throwsA(isA<ProductValidationException>()),
      );
      expect(store.count(), 2);
      expect(repository.listProducts(), hasLength(1));
    });

    test('编辑为其他商品 SKU 被拒绝，保持自身 SKU 允许', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final first = repository.createProduct(
        sku: 'SKU-A',
        name: '商品 A',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );
      repository.createProduct(
        sku: 'SKU-B',
        name: '商品 B',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(12),
      );

      expect(
        () =>
            repository.updateProduct(productId: first.productId, sku: 'SKU-B'),
        throwsA(isA<ProductValidationException>()),
      );
      expect(store.count(), 4);

      final unchanged = repository.updateProduct(
        productId: first.productId,
        sku: 'SKU-A',
        name: '商品 A 改名',
      );
      expect(unchanged.sku, 'SKU-A');
      expect(unchanged.name, '商品 A 改名');
      expect(store.count(), 5);
    });

    test('历史重复 SKU 扫码不静默选择', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final productRepository = _repositoryFor(store);
      productRepository.createProduct(
        sku: 'DUP-1',
        name: 'Z 商品',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );
      // 绕过仓储校验直接写入历史重复 SKU 事件，模拟历史数据。
      store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'product.created',
        payload: <String, Object?>{
          'product_id': newEventId(),
          'sku': 'DUP-1',
          'name': 'A 商品',
          'category': '饮料',
          'unit': '瓶',
          'initial_price': 12,
        },
      );
      final checkout = CheckoutRepository(
        eventStore: store,
        localStore: CheckoutLocalStore(store.database),
        productRepository: productRepository,
        permissions: CheckoutPermissions(store),
        storeId: 'store-test',
        deviceId: 'device-test',
      );

      expect(
        () => checkout.findProductByBarcode('DUP-1'),
        throwsA(
          predicate<CheckoutException>(
            (CheckoutException error) => error.message.contains('多个商品'),
          ),
        ),
      );
      expect(checkout.findProductByBarcode('UNKNOWN-SKU'), isNull);
    });
  });

  group('ProductRepository listProductsBySku', () {
    test('按 SKU trim 精确匹配并可排除自身', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final first = repository.createProduct(
        sku: 'SKU-001',
        name: '商品 A',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      repository.createProduct(
        sku: 'SKU-002',
        name: '商品 B',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(4.5),
      );

      expect(
        repository.listProductsBySku(' SKU-001 ').map((p) => p.productId),
        <String>[first.productId],
      );
      expect(repository.listProductsBySku('SKU-002'), hasLength(1));
      expect(repository.listProductsBySku('UNKNOWN'), isEmpty);
      expect(
        repository.listProductsBySku(
          'SKU-001',
          excludeProductId: first.productId,
        ),
        isEmpty,
      );
    });

    test('返回历史重复 SKU 的全部匹配', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      repository.createProduct(
        sku: 'DUP-1',
        name: '商品 A',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );
      store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'product.created',
        payload: <String, Object?>{
          'product_id': newEventId(),
          'sku': 'DUP-1',
          'name': '商品 B',
          'category': '饮料',
          'unit': '瓶',
          'initial_price': 12,
        },
      );

      expect(repository.listProductsBySku('DUP-1'), hasLength(2));
    });
  });
}
