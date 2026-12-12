import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';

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
        initialPrice: 3.5,
      );

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(1));
      expect(events.single.type, 'product.created');
      expect(events.single.payload['product_id'], product.productId);
      expect(events.single.payload['sku'], 'SKU-001');
      expect(events.single.payload['name'], '可口可乐');
      expect(events.single.payload['initial_price'], 3.5);

      final listed = repository.listProducts().single;
      expect(listed.productId, product.productId);
      expect(listed.currentPrice, 3.5);
      expect(listed.active, isTrue);
    });

    test('商品编辑写入 product.updated 事件并保留旧值', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
      );

      repository.updateProduct(
        productId: product.productId,
        sku: 'SKU-001',
        name: '可口可乐 500ml',
        category: '碳酸饮料',
        unit: '瓶',
      );

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(2));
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
        initialPrice: 3.5,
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
        initialPrice: 3.5,
      );

      repository.changePrice(
        productId: product.productId,
        newPrice: 4.0,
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
      expect(history.single.oldPrice, 3.5);
      expect(history.single.newPrice, 4.0);
      expect(history.single.operatorId, '王五');

      expect(repository.listProducts().single.currentPrice, 4.0);
    });

    test('多次改价保留完整价格历史', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
      );

      repository.changePrice(
        productId: product.productId,
        newPrice: 4.0,
        operatorId: '张三',
      );
      repository.changePrice(
        productId: product.productId,
        newPrice: 5.0,
        operatorId: '李四',
      );

      final history = repository.priceHistory(product.productId);
      expect(history, hasLength(2));
      expect(history[0].oldPrice, 3.5);
      expect(history[0].newPrice, 4.0);
      expect(history[0].operatorId, '张三');
      expect(history[1].oldPrice, 4.0);
      expect(history[1].newPrice, 5.0);
      expect(history[1].operatorId, '李四');
      expect(repository.listProducts().single.currentPrice, 5.0);
    });

    test('所有变更事件按序追加且不修改历史', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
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
        newPrice: 4.0,
        operatorId: '王五',
      );

      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type).toList(), <String>[
        'product.created',
        'product.updated',
        'product.updated',
        'price.changed',
      ]);
      expect(events.map((event) => event.seq).toList(), <int>[1, 2, 3, 4]);
      expect(events.map((event) => event.eventId).toSet(), hasLength(4));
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
        initialPrice: 3.5,
      );
      firstRepository.changePrice(
        productId: product.productId,
        newPrice: 4.0,
        operatorId: '王五',
      );
      firstStore.database.dispose();

      final secondStore = SqliteEventStore(openLedgerDatabase(databasePath));
      addTearDown(secondStore.database.dispose);
      final secondRepository = ProductRepository.open(secondStore);

      final restored = secondRepository.listProducts().single;
      expect(restored.productId, product.productId);
      expect(restored.name, '可口可乐');
      expect(restored.currentPrice, 4.0);

      final history = secondRepository.priceHistory(product.productId);
      expect(history, hasLength(1));
      expect(history.single.oldPrice, 3.5);
      expect(history.single.newPrice, 4.0);
      expect(history.single.operatorId, '王五');
      expect(secondStore.count(), 2);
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
          initialPrice: 3.5,
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.createProduct(
          sku: 'SKU-001',
          name: '',
          category: '饮料',
          unit: '瓶',
          initialPrice: 3.5,
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.createProduct(
          sku: 'SKU-001',
          name: '可口可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: -1,
        ),
        throwsArgumentError,
      );
      expect(store.count(), 0);

      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
      );
      expect(
        () => repository.changePrice(
          productId: product.productId,
          newPrice: 3.5,
          operatorId: '王五',
        ),
        throwsArgumentError,
      );
      expect(
        () => repository.changePrice(
          productId: product.productId,
          newPrice: 4.0,
          operatorId: ' ',
        ),
        throwsArgumentError,
      );
      expect(store.count(), 1);
    });
  });
}
