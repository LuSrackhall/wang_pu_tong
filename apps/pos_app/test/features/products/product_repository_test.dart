import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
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

StockRepository _stockRepositoryFor(SqliteEventStore store) {
  return StockRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

void main() {
  group('ProductRepository 事件写入', () {
    test('商品建档只写入一条 stock.unit.created 事件并更新投影', () {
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
      expect(events, hasLength(1));
      final unitEvent = events.single;
      expect(unitEvent.type, 'stock.unit.created');
      expect(unitEvent.payload['stock_unit_id'], product.stockUnitId);
      expect(unitEvent.payload['barcode'], 'SKU-001');
      expect(unitEvent.payload['unit'], '瓶');
      expect(unitEvent.payload['name'], '可口可乐');
      expect(unitEvent.payload['category'], '饮料');
      expect(unitEvent.payload['price_cents'], 350);
      expect(unitEvent.payload['operator_id'], '');
      expect(unitEvent.payload.containsKey('sku'), isFalse);
      expect(unitEvent.payload.containsKey('initial_price'), isFalse);
      final StockUnitRecord stockUnit = repository.stockUnit(
        unitEvent.payload['stock_unit_id']! as String,
      )!;
      expect(stockUnit.stockUnitId, product.stockUnitId);
      expect(stockUnit.priceCents, 350);

      final listed = repository.listStockUnits().single;
      expect(listed.stockUnitId, product.stockUnitId);
      expect(listed.name, '可口可乐');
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
      expect(events, hasLength(2));
      expect(events[0].type, 'stock.unit.created');
      final moved = events.last;
      expect(moved.type, 'stock.moved');
      final String stockUnitId = events[0].payload['stock_unit_id']! as String;
      expect(moved.payload['stock_unit_id'], stockUnitId);
      expect(moved.payload['direction'], 'in');
      expect(moved.payload['qty'], 12);
      expect(moved.payload['delta'], 12);
      expect(moved.payload['reason'], '期初库存');

      final projection = SqliteProjectionStore(store).restore();
      expect(projection.inventory.stockFor(stockUnitId), 12);
      expect(
        repository.stockUnit(stockUnitId)!.stockUnitId,
        product.stockUnitId,
      );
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
        <String>['stock.unit.created'],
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

    test('createProduct 两事件按 stock.unit.created → stock.moved 追加', () {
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
        'stock.unit.created',
        'stock.moved',
      ]);
      final stockUnit = repository.stockUnit(
        events[0].payload['stock_unit_id']! as String,
      )!;
      expect(stockUnit.stockUnitId, product.stockUnitId);
      expect(stockUnit.priceCents, 350);
      expect(stockUnit.barcode, 'SKU-001');
      expect(stockUnit.unit, '瓶');
      expect(events[1].payload['stock_unit_id'], stockUnit.stockUnitId);
      expect(repository.stockForStockUnit(stockUnit.stockUnitId), 12);
    });

    test(
      'createProduct 的 (barcode, unit) 已占用时抛 StockUnitConflictException',
      () {
        final store = SqliteEventStore(openInMemoryLedgerDatabase());
        final repository = _repositoryFor(store);
        repository.createProduct(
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
          barcode: '6900000000012',
          name: '可口可乐',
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
        expect(store.count(), 2);
        expect(repository.listStockUnits(), hasLength(2));
      },
    );

    test('商品编辑按 stockUnitId 写 stock.unit.updated 并保留旧值', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final stock = _stockRepositoryFor(store);
      final extraUnit = stock.createStockUnit(
        barcode: 'SKU-002',
        unit: '箱',
        priceCents: 3000,
        name: '可口可乐',
      );
      stock.createStockUnitGroup(<String>[
        product.stockUnitId,
        extraUnit.stockUnitId,
      ]);

      final updated = repository.updateStockUnit(
        stockUnitId: product.stockUnitId,
        name: '可口可乐 500ml',
        category: '碳酸饮料',
      );

      final events = store.eventsForDevice('device-test');
      final updates = events
          .where((event) => event.type == 'stock.unit.updated')
          .toList();
      expect(updates, hasLength(1));
      expect(updates.single.payload['stock_unit_id'], product.stockUnitId);
      final changedFields =
          updates.single.payload['changed_fields'] as List<Object?>;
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
      final oldValues = updates.single.payload['old_values'] as Map;
      expect(oldValues['name'], '可口可乐');
      expect(oldValues['category'], '饮料');
      expect(events.any((event) => event.type == 'product.updated'), isFalse);

      expect(updated.name, '可口可乐 500ml');
      expect(updated.category, '碳酸饮料');
      expect(repository.stockUnit(extraUnit.stockUnitId)!.name, '可口可乐');
    });

    test('停用与启用只作用于单条 stockUnitId，不连带同款组其它规格', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final stock = _stockRepositoryFor(store);
      final other = stock.createStockUnit(
        barcode: 'SKU-002',
        unit: '箱',
        priceCents: 3000,
        name: '可口可乐',
      );
      stock.createStockUnitGroup(<String>[
        product.stockUnitId,
        other.stockUnitId,
      ]);

      stock.deactivateStockUnit(product.stockUnitId, reason: '手动停用');
      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type).toList(), <String>[
        'stock.unit.created',
        'stock.unit.created',
        'stock.unit.group.joined',
        'stock.unit.group.joined',
        'stock.unit.deactivated',
      ]);
      expect(events.last.payload['stock_unit_id'], product.stockUnitId);
      expect(repository.stockUnit(product.stockUnitId)!.active, isFalse);
      expect(repository.stockUnit(other.stockUnitId)!.active, isTrue);

      stock.activateStockUnit(product.stockUnitId);
      final reactivated = store.eventsForDevice('device-test').last;
      expect(reactivated.type, 'stock.unit.reactivated');
      expect(reactivated.payload['stock_unit_id'], product.stockUnitId);
      expect(repository.stockUnit(product.stockUnitId)!.active, isTrue);
      expect(repository.stockUnit(other.stockUnitId)!.active, isTrue);
      expect(events.any((event) => event.type == 'product.updated'), isFalse);
    });

    test('改价写入 stock.unit.updated 事件，保留旧价、新价与操作人', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final stock = _stockRepositoryFor(store);
      final unit = repository.listStockUnits().single;

      stock.updateStockUnit(
        stockUnitId: unit.stockUnitId,
        priceCents: 400,
        operatorId: '王五',
        effectiveAt: DateTime.utc(2026, 1, 2, 3, 4),
      );

      final event = store.eventsForDevice('device-test').last;
      expect(event.type, 'stock.unit.updated');
      expect(event.payload['stock_unit_id'], unit.stockUnitId);
      final changedFields = event.payload['changed_fields'] as List<Object?>;
      expect(
        changedFields.any(
          (Object? item) => item is Map && item['price_cents'] == 400,
        ),
        isTrue,
      );
      final oldValues = event.payload['old_values'] as Map;
      expect(oldValues['price_cents'], 350);
      expect(event.payload['operator_id'], '王五');
      expect(event.payload['effective_at'], '2026-01-02T03:04:00.000Z');

      final history = repository.priceHistory(product.stockUnitId);
      expect(history, hasLength(1));
      expect(history.single.stockUnitId, unit.stockUnitId);
      expect(history.single.oldPrice, Money.fromYuan(3.5));
      expect(history.single.newPrice, Money.fromYuan(4.0));
      expect(history.single.operatorId, '王五');
      expect(repository.stockUnit(unit.stockUnitId)!.priceCents, 400);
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
      final stock = _stockRepositoryFor(store);
      final unit = repository.listStockUnits().single;

      stock.updateStockUnit(
        stockUnitId: unit.stockUnitId,
        priceCents: 400,
        operatorId: '张三',
      );
      stock.updateStockUnit(
        stockUnitId: unit.stockUnitId,
        priceCents: 500,
        operatorId: '李四',
      );

      final history = repository.priceHistory(product.stockUnitId);
      expect(history, hasLength(2));
      expect(history[0].oldPrice, Money.fromYuan(3.5));
      expect(history[0].newPrice, Money.fromYuan(4.0));
      expect(history[0].operatorId, '张三');
      expect(history[1].oldPrice, Money.fromYuan(4.0));
      expect(history[1].newPrice, Money.fromYuan(5.0));
      expect(history[1].operatorId, '李四');
      expect(repository.stockUnit(unit.stockUnitId)!.priceCents, 500);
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

      repository.updateStockUnit(
        stockUnitId: product.stockUnitId,
        name: '可口可乐 500ml',
        category: '饮料',
      );
      _stockRepositoryFor(store).deactivateStockUnit(product.stockUnitId);
      _stockRepositoryFor(store).updateStockUnit(
        stockUnitId: repository.listStockUnits().single.stockUnitId,
        priceCents: 400,
        operatorId: '王五',
      );

      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type).toList(), <String>[
        'stock.unit.created',
        'stock.unit.updated',
        'stock.unit.deactivated',
        'stock.unit.updated',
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
        initialPrice: Money.fromYuan(3.5),
      );
      final unit = firstRepository.listStockUnits().single;
      _stockRepositoryFor(firstStore).updateStockUnit(
        stockUnitId: unit.stockUnitId,
        priceCents: 400,
        operatorId: '王五',
      );
      firstStore.database.dispose();

      final secondStore = SqliteEventStore(openLedgerDatabase(databasePath));
      addTearDown(secondStore.database.dispose);
      final secondRepository = ProductRepository.open(secondStore);

      final restored = secondRepository.listStockUnits().single;
      expect(restored.stockUnitId, product.stockUnitId);
      expect(restored.name, '可口可乐');
      expect(secondRepository.stockUnit(unit.stockUnitId)!.priceCents, 400);

      final history = secondRepository.priceHistory(product.stockUnitId);
      expect(history, hasLength(1));
      expect(history.single.oldPrice, Money.fromYuan(3.5));
      expect(history.single.newPrice, Money.fromYuan(4.0));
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

      repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final unit = repository.listStockUnits().single;
      expect(
        () => _stockRepositoryFor(
          store,
        ).updateStockUnit(stockUnitId: unit.stockUnitId, priceCents: -1),
        throwsArgumentError,
      );
      expect(store.count(), 1);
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
        throwsA(isA<StockUnitConflictException>()),
      );
      expect(store.count(), 1);
      expect(repository.listStockUnits(), hasLength(1));
    });

    test('编辑名称写 stock.unit.updated，不影响其它商品', () {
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

      final updated = repository.updateStockUnit(
        stockUnitId: first.stockUnitId,
        name: '商品 A 改名',
      );
      expect(updated.name, '商品 A 改名');
      expect(updated.barcode, 'SKU-A');
      expect(updated.unit, '瓶');
      expect(repository.listStockUnits(), hasLength(2));
      expect(store.count(), 3);
    });
  });

  group('ProductRepository 条码查询与唯一性', () {
    test('按条码 trim 精确匹配并可排除自身', () {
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
        repository
            .listStockUnitsByBarcode(' SKU-001 ')
            .map((u) => u.stockUnitId),
        <String>[first.stockUnitId],
      );
      expect(repository.listStockUnitsByBarcode('SKU-002'), hasLength(1));
      expect(repository.listStockUnitsByBarcode('UNKNOWN'), isEmpty);
      expect(
        repository.listStockUnitsByBarcode(
          'SKU-001',
          excludeStockUnitId: first.stockUnitId,
        ),
        isEmpty,
      );
    });

    test('同条码不同单位允许共存且 (barcode, unit) 唯一', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      repository.createProduct(
        sku: 'DUP-1',
        name: '商品 A',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );
      repository.createProduct(
        sku: 'DUP-1',
        name: '商品 B',
        category: '饮料',
        unit: '箱',
        initialPrice: Money.fromYuan(12),
      );

      expect(repository.listStockUnitsByBarcode('DUP-1'), hasLength(2));
      expect(
        () => repository.createProduct(
          sku: 'DUP-1',
          name: '商品 C',
          category: '饮料',
          unit: '瓶',
          initialPrice: Money.fromYuan(12),
        ),
        throwsA(isA<StockUnitConflictException>()),
      );
    });
  });

  group('R-6 验收回归（AC-022）', () {
    test('新建可售商品只有一条 stock.unit.created 记录且无重复字段', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      final unit = repository.createProduct(
        sku: '6901234567890',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );

      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type), <String>['stock.unit.created']);
      expect(events.single.payload['stock_unit_id'], unit.stockUnitId);
      expect(events.single.payload['barcode'], '6901234567890');
      expect(events.single.payload['price_cents'], 350);
      expect(events.single.payload.containsKey('sku'), isFalse);
      expect(events.single.payload.containsKey('initial_price'), isFalse);
      expect(repository.listStockUnits(), hasLength(1));
    });

    test('改价后 checkout 的 unitPrice 等于新价，仅追加一条 stock.unit.updated', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final stock = _stockRepositoryFor(store);
      final checkout = CheckoutRepository.open(store);
      final shifts = ShiftRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
      );

      final unit = repository.createProduct(
        sku: '6901234567890',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
        initialStock: 5,
      );
      stock.updateStockUnit(stockUnitId: unit.stockUnitId, priceCents: 480);
      expect(
        store.eventsForDevice('device-test').map((event) => event.type),
        <String>['stock.unit.created', 'stock.moved', 'stock.unit.updated'],
      );

      shifts.openShift(operatorId: '店员', openingCash: Money.zero);
      final draft = checkout.createDraft().copyWith(
        lines: <CheckoutLine>[
          CheckoutLine.fromStockUnit(repository.stockUnit(unit.stockUnitId)!),
        ],
      );
      expect(draft.lines.single.unitPrice, Money.fromYuan(4.8));

      checkout.commitSale(
        draft: draft,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(method: PaymentMethods.cash, amount: draft.total),
        ],
        shiftId: shifts.currentOpenShift()!.shiftId,
      );
      final sale = store.latest().firstWhere(
        (event) => event.type == 'sale.committed',
      );
      final saleLine =
          (sale.payload['lines']! as List<Object?>).single!
              as Map<String, Object?>;
      expect(saleLine['unit_price'], 4.8);
      expect(saleLine['unit_price_cents'], 480);
    });

    test('改条码与单位只改一个库存单位记录（stock.unit.updated）', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final stock = _stockRepositoryFor(store);

      final unit = repository.createProduct(
        sku: '6901234567890',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      stock.updateStockUnit(
        stockUnitId: unit.stockUnitId,
        barcode: '6901234567899',
        unit: '罐',
      );

      final events = store.eventsForDevice('device-test');
      expect(events.map((event) => event.type), <String>[
        'stock.unit.created',
        'stock.unit.updated',
      ]);
      expect(repository.listStockUnits(), hasLength(1));
      final updated = repository.stockUnit(unit.stockUnitId)!;
      expect(updated.barcode, '6901234567899');
      expect(updated.unit, '罐');
      expect(updated.name, '可口可乐');
      expect(updated.priceCents, 350);
    });
  });
}
