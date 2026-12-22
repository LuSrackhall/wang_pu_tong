import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

class _Harness {
  _Harness(this.store) {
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
  }

  final SqliteEventStore store;
  late final ProductRepository productRepository;
  late final CheckoutRepository checkoutRepository;

  ProductRecord createProduct({
    String sku = '690000000001',
    num initialStock = 100,
  }) {
    return productRepository.createProduct(
      sku: sku,
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
      initialStock: initialStock,
    );
  }

  StockUnitRecord stockUnitFor(ProductRecord product) {
    return productRepository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single;
  }

  CartDraft draftWith(ProductRecord product, {num qty = 1}) {
    final draft = checkoutRepository.createDraft();
    final updated = draft.copyWith(
      lines: <CheckoutLine>[
        CheckoutLine.fromStockUnit(stockUnitFor(product), product, qty: qty),
      ],
    );
    checkoutRepository.saveDraft(updated);
    return updated;
  }
}

void main() {
  group('CheckoutRepository 结账', () {
    test('结账写入 sale.committed 事件并记录支付方式与金额', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      final result = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.wechat,
            amount: Money.fromYuan(7),
          ),
        ],

        shiftId: 'shift-test',
      );

      expect(result.duplicate, isFalse);
      expect(result.receipt.total, Money.fromYuan(7));

      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed')
          .toList();
      expect(saleEvents, hasLength(1));
      final payload = saleEvents.single.payload;
      expect(payload['sale_id'], draft.saleId);
      expect(payload['total'], 7);
      expect(payload['operator_id'], '店员小王');
      expect(payload['shift_id'], 'shift-test');

      final lines = payload['lines']! as List<Object?>;
      final line = lines.single! as Map<String, Object?>;
      expect(line['product_id'], product.productId);
      expect(line['sku'], product.sku);
      expect(line['qty'], 2);
      expect(line['unit_price'], 3.5);
      expect(line['discount'], 0);

      final payments = payload['payments']! as List<Object?>;
      final payment = payments.single! as Map<String, Object?>;
      expect(payment['method'], PaymentMethods.wechat);
      expect(payment['amount'], 7);

      final projection = SqliteProjectionStore(harness.store).restore();
      expect(projection.sales.summary.grossSales, Money.fromYuan(7));
      expect(projection.sales.summary.saleCount, 1);
      expect(
        projection.sales.summary.paymentTotals[PaymentMethods.wechat],
        Money.fromYuan(7),
      );
      expect(
        harness.checkoutRepository.loadOrCreateActiveDraft().isEmpty,
        isTrue,
      );
    });

    test('结账按行数量扣减库存并记销售出库流水', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-test',
      );

      final projection = SqliteProjectionStore(harness.store).restore();
      final String stockUnitId = harness.stockUnitFor(product).stockUnitId;
      expect(projection.inventory.stockFor(stockUnitId), 98);

      final movements = projection.inventory
          .movementsFor(stockUnitId)
          .where((movement) => movement.reason == '销售出库')
          .toList();
      expect(movements, hasLength(1));
      expect(movements.single.direction, 'out');
      expect(movements.single.qty, 2);
      expect(movements.single.delta, -2);
      expect(movements.single.reason, '销售出库');
      expect(movements.single.reference, draft.saleId);

      final stockEvents = harness.store
          .eventsForDevice('device-test')
          .where(
            (LedgerEvent event) =>
                event.type == 'stock.moved' &&
                event.payload['reason'] == '销售出库',
          )
          .toList();
      expect(stockEvents, hasLength(1));
      expect(stockEvents.single.payload['operator_id'], '店员小王');
      expect(
        stockEvents.single.payload['movement_id'],
        movements.single.movementId,
      );
    });

    test('库存不足时拒绝结账并提示先拆箱', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct(initialStock: 1);
      final draft = harness.draftWith(product, qty: 2);

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: '店员小王',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(7),
            ),
          ],
          shiftId: 'shift-test',
        ),
        throwsA(
          predicate<CheckoutException>(
            (error) =>
                error.message.contains('库存不足') && error.message.contains('先拆箱'),
          ),
        ),
      );

      final events = harness.store.eventsForDevice('device-test');
      expect(
        events.where((LedgerEvent event) => event.type == 'sale.committed'),
        isEmpty,
      );
      expect(
        events.where((LedgerEvent event) => event.type == 'stock.moved'),
        hasLength(1),
      );
      final projection = SqliteProjectionStore(harness.store).restore();
      expect(
        projection.inventory.stockFor(
          harness.stockUnitFor(product).stockUnitId,
        ),
        1,
      );
    });

    test('多行商品分别按各自数量扣减库存', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final first = harness.createProduct(sku: '690000000001');
      final second = harness.createProduct(sku: '690000000002');
      final draft = harness.checkoutRepository.createDraft();
      final populated = draft.copyWith(
        lines: <CheckoutLine>[
          CheckoutLine.fromStockUnit(
            harness.stockUnitFor(first),
            first,
            qty: 2,
          ),
          CheckoutLine.fromStockUnit(
            harness.stockUnitFor(second),
            second,
            qty: 3,
          ),
        ],
      );
      harness.checkoutRepository.saveDraft(populated);

      harness.checkoutRepository.commitSale(
        draft: populated,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(method: PaymentMethods.cash, amount: populated.total),
        ],
        shiftId: 'shift-test',
      );

      final projection = SqliteProjectionStore(harness.store).restore();
      final String firstUnitId = harness.stockUnitFor(first).stockUnitId;
      final String secondUnitId = harness.stockUnitFor(second).stockUnitId;
      expect(projection.inventory.stockFor(firstUnitId), 98);
      expect(projection.inventory.stockFor(secondUnitId), 97);
      expect(
        projection.inventory
            .movementsFor(firstUnitId)
            .where((movement) => movement.reason == '销售出库')
            .single
            .delta,
        -2,
      );
      expect(
        projection.inventory
            .movementsFor(secondUnitId)
            .where((movement) => movement.reason == '销售出库')
            .single
            .delta,
        -3,
      );
    });

    test('重复提交同一草稿不重复扣减库存', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-test',
      );
      final second = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-test',
      );

      expect(second.duplicate, isTrue);
      final projection = SqliteProjectionStore(harness.store).restore();
      expect(
        projection.inventory.stockFor(
          harness.stockUnitFor(product).stockUnitId,
        ),
        98,
      );
      expect(
        harness.store
            .eventsForDevice('device-test')
            .where(
              (LedgerEvent event) =>
                  event.type == 'stock.moved' &&
                  event.payload['reason'] == '销售出库',
            ),
        hasLength(1),
      );
    });

    test('改价行在事件中保留原价与授权人', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product);
      final overridden = draft.copyWith(
        lines: <CheckoutLine>[
          draft.lines.single.withPrice(
            newPrice: Money.fromYuan(3),
            authorizedBy: '店长',
          ),
        ],
      );

      harness.checkoutRepository.commitSale(
        draft: overridden,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(3),
          ),
        ],

        shiftId: 'shift-test',
      );

      final event = harness.store
          .eventsForDevice('device-test')
          .firstWhere((LedgerEvent event) => event.type == 'sale.committed');
      final line =
          (event.payload['lines']! as List<Object?>).single!
              as Map<String, Object?>;
      final override = line['price_override']! as Map<String, Object?>;
      expect(override['original_price'], 3.5);
      expect(override['authorized_by'], '店长');
    });

    test('重复提交同一草稿不重复计账', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      final first = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],

        shiftId: 'shift-test',
      );
      final second = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],

        shiftId: 'shift-test',
      );

      expect(first.duplicate, isFalse);
      expect(second.duplicate, isTrue);
      expect(second.eventId, first.eventId);

      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed')
          .toList();
      expect(saleEvents, hasLength(1));

      final projection = SqliteProjectionStore(harness.store).restore();
      expect(projection.sales.summary.grossSales, Money.fromYuan(7));
      expect(projection.sales.summary.saleCount, 1);
    });

    test('崩溃窗口恢复的草稿被编辑后提交应报错且不重复计账', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      final first = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: '店员小王',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-test',
      );

      final recovered = draft.copyWith(
        lines: <CheckoutLine>[
          ...draft.lines,
          CheckoutLine.fromProduct(product),
        ],
        updatedAt: DateTime.utc(2026, 2, 3, 10, 45),
      );
      harness.checkoutRepository.saveDraft(recovered);

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: recovered,
          operatorId: '店员小王',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(10.5),
            ),
          ],
          shiftId: 'shift-test',
        ),
        throwsA(
          predicate<CheckoutException>(
            (CheckoutException error) => error.message.contains('不一致'),
          ),
        ),
      );

      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed')
          .toList();
      expect(saleEvents, hasLength(1));
      expect(saleEvents.single.eventId, first.eventId);
      expect(saleEvents.single.payload['total'], 7);
      final localStore = CheckoutLocalStore(harness.store.database);
      expect(localStore.activeDraft()!.draftId, draft.draftId);
    });

    test('仅修改支付方式/操作人/班次的重复提交被拒绝且账本保持原值', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      final first = harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: 'op1',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-1',
      );
      expect(first.duplicate, isFalse);

      // 模拟崩溃：已提交的草稿仍留在本地。
      harness.checkoutRepository.saveDraft(draft);

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: 'op2',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.wechat,
              amount: Money.fromYuan(7),
            ),
          ],
          shiftId: 'shift-2',
        ),
        throwsA(
          predicate<CheckoutException>(
            (CheckoutException error) => error.message.contains('不一致'),
          ),
        ),
      );

      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed')
          .toList();
      expect(saleEvents, hasLength(1));
      final payload = saleEvents.single.payload;
      expect(payload['operator_id'], 'op1');
      expect(payload['shift_id'], 'shift-1');
      final payments = payload['payments']! as List<Object?>;
      final payment = payments.single! as Map<String, Object?>;
      expect(payment['method'], PaymentMethods.cash);
      expect(payment['amount'], 7);
      final localStore = CheckoutLocalStore(harness.store.database);
      expect(localStore.activeDraft()!.draftId, draft.draftId);
    });

    test('仅拆分支付组成不同也拒绝重复提交', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product, qty: 2);

      harness.checkoutRepository.commitSale(
        draft: draft,
        operatorId: 'op1',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(7),
          ),
        ],
        shiftId: 'shift-1',
      );
      harness.checkoutRepository.saveDraft(draft);

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: 'op1',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(3),
            ),
            CheckoutPayment(
              method: PaymentMethods.wechat,
              amount: Money.fromYuan(4),
            ),
          ],
          shiftId: 'shift-1',
        ),
        throwsA(
          predicate<CheckoutException>(
            (CheckoutException error) => error.message.contains('不一致'),
          ),
        ),
      );

      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed');
      expect(saleEvents, hasLength(1));
    });

    test('事务失败回滚后草稿保留且无提交标记', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product);

      harness.store.database.execute(
        'CREATE TRIGGER fail_committed BEFORE INSERT ON '
        'checkout_committed_sales BEGIN SELECT RAISE(ABORT, "forced"); END;',
      );
      addTearDown(() {
        harness.store.database.execute('DROP TRIGGER IF EXISTS fail_committed');
      });

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: '店员小王',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(3.5),
            ),
          ],
          shiftId: 'shift-test',
        ),
        throwsA(anything),
      );

      expect(
        harness.store
            .eventsForDevice('device-test')
            .where((LedgerEvent event) => event.type == 'sale.committed'),
        isEmpty,
      );
      final localStore = CheckoutLocalStore(harness.store.database);
      expect(localStore.committedEventId(draft.saleId), isNull);
      expect(localStore.activeDraft()!.draftId, draft.draftId);
    });

    test('旧记录无指纹时拒绝重复提交', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product);
      harness.store.database.execute(
        'INSERT INTO checkout_committed_sales '
        '(sale_id, event_id, committed_at_ms) VALUES (?, ?, ?)',
        <Object?>[draft.saleId, 'legacy-event', 1],
      );

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: '店员小王',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(3.5),
            ),
          ],
          shiftId: 'shift-test',
        ),
        throwsA(isA<CheckoutException>()),
      );
      expect(
        harness.store
            .eventsForDevice('device-test')
            .where((LedgerEvent event) => event.type == 'sale.committed'),
        isEmpty,
      );
    });

    test('支付金额合计不一致时拒绝提交且不写事件', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final draft = harness.draftWith(product);

      expect(
        () => harness.checkoutRepository.commitSale(
          draft: draft,
          operatorId: '店员小王',
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(3),
            ),
          ],

          shiftId: 'shift-test',
        ),
        throwsA(isA<CheckoutException>()),
      );
      final saleEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'sale.committed');
      expect(saleEvents, isEmpty);
    });
  });

  group('CheckoutRepository 草稿与权限', () {
    test('重启后未结单草稿不丢失', () {
      final directory = Directory.systemTemp.createTempSync('wpt-checkout-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final databasePath = '${directory.path}/ledger.db';

      final firstStore = SqliteEventStore(openLedgerDatabase(databasePath));
      final first = _Harness(firstStore);
      final product = first.createProduct();
      final draft = first.draftWith(product, qty: 3);
      firstStore.database.dispose();

      final secondStore = SqliteEventStore(openLedgerDatabase(databasePath));
      addTearDown(secondStore.database.dispose);
      final second = _Harness(secondStore);

      final restored = second.checkoutRepository.loadOrCreateActiveDraft();
      expect(restored.draftId, draft.draftId);
      expect(restored.saleId, draft.saleId);
      expect(restored.lines, hasLength(1));
      expect(restored.lines.single.productId, product.productId);
      expect(restored.lines.single.qty, 3);
      expect(restored.total, Money.fromYuan(10.5));
    });

    test('挂单与取单跨重启保留备注和行项目', () {
      final directory = Directory.systemTemp.createTempSync('wpt-checkout-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final databasePath = '${directory.path}/ledger.db';

      final firstStore = SqliteEventStore(openLedgerDatabase(databasePath));
      final first = _Harness(firstStore);
      final product = first.createProduct();
      final draft = first.draftWith(product, qty: 2);
      first.checkoutRepository.holdDraft(draft, note: '顾客A');
      expect(
        first.checkoutRepository.loadOrCreateActiveDraft().isEmpty,
        isTrue,
      );
      firstStore.database.dispose();

      final secondStore = SqliteEventStore(openLedgerDatabase(databasePath));
      addTearDown(secondStore.database.dispose);
      final second = _Harness(secondStore);

      final held = second.checkoutRepository.heldDrafts();
      expect(held, hasLength(1));
      expect(held.single.note, '顾客A');
      expect(held.single.status, DraftStatus.held);

      final retrieved = second.checkoutRepository.retrieveDraft(
        held.single.draftId,
      );
      expect(retrieved.status, DraftStatus.active);
      expect(retrieved.lines.single.qty, 2);
      expect(second.checkoutRepository.heldDrafts(), isEmpty);
      expect(
        second.checkoutRepository.loadOrCreateActiveDraft().draftId,
        retrieved.draftId,
      );
    });

    test('管理授权码校验与修改', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);

      // 未设置管理授权码时不再有 8888 默认值，任何授权码都校验失败。
      expect(harness.checkoutRepository.verifyManagerPin('8888'), isFalse);
      expect(harness.checkoutRepository.verifyManagerPin('0000'), isFalse);
      expect(harness.checkoutRepository.isManagerPinConfigured, isFalse);

      harness.checkoutRepository.setManagerPin('4321');
      expect(harness.checkoutRepository.isManagerPinConfigured, isTrue);
      expect(harness.checkoutRepository.verifyManagerPin('8888'), isFalse);
      expect(harness.checkoutRepository.verifyManagerPin('4321'), isTrue);
    });
  });
}
