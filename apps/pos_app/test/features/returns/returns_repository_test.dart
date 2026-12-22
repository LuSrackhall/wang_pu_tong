import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/returns/data/returns_repository.dart';
import 'package:pos_app/features/returns/domain/return_models.dart';

class _Harness {
  _Harness() : store = SqliteEventStore(openInMemoryLedgerDatabase()) {
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    var current = DateTime.utc(2026, 3, 4, 9, 30);
    DateTime clock() {
      final value = current;
      current = current.add(const Duration(minutes: 1));
      return value;
    }

    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    checkout = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: products,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    returns = ReturnsRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
  }

  final SqliteEventStore store;
  late final ProductRepository products;
  late final CheckoutRepository checkout;
  late final ReturnsRepository returns;

  ProductRecord createProduct({
    String sku = '690000000001',
    String name = '可口可乐',
    Money price = const Money.cents(1000),
    num initialStock = 100,
  }) {
    return products.createProduct(
      sku: sku,
      name: name,
      category: '饮料',
      unit: '瓶',
      initialPrice: price,
      initialStock: initialStock,
    );
  }

  StockUnitRecord stockUnitFor(ProductRecord product) => products
      .listStockUnits()
      .where((StockUnitRecord unit) => unit.productId == product.productId)
      .single;

  CommitSaleResult sell(
    ProductRecord product, {
    num qty = 1,
    Money discount = Money.zero,
    String operatorId = '店员',
  }) {
    final CartDraft draft = checkout.createDraft();
    final CartDraft populated = draft.copyWith(
      lines: <CheckoutLine>[
        CheckoutLine(
          productId: product.productId,
          stockUnitId: stockUnitFor(product).stockUnitId,
          sku: product.sku,
          name: product.name,
          qty: qty,
          unitPrice: product.currentPrice,
          discount: discount,
        ),
      ],
    );
    checkout.saveDraft(populated);
    return checkout.commitSale(
      draft: populated,
      operatorId: operatorId,
      payments: <CheckoutPayment>[
        CheckoutPayment(method: PaymentMethods.cash, amount: populated.total),
      ],

      shiftId: 'shift-test',
    );
  }
}

ReturnAudit _commit(
  _Harness harness,
  String saleId,
  String productId, {
  required num qty,
  String reason = '客户退货',
  String operator = '店员小王',
  String authorizedBy = '店长',
  String pin = '8888',
  String refundMethod = PaymentMethods.cash,
}) {
  final SaleReturnView view = harness.returns.saleView(saleId)!;
  final ReturnableLine line = view.lines.firstWhere(
    (ReturnableLine candidate) => candidate.line.productId == productId,
  );
  return harness.returns.commitReturn(
    saleId: saleId,
    quantities: <String, num>{line.lineId: qty},
    refundMethod: refundMethod,
    reason: reason,
    operatorId: operator,
    authorizedBy: authorizedBy,
    authorizationCode: pin,
  );
}

void main() {
  group('ReturnsRepository 退货', () {
    test('按原单退货写入 return.committed 并保留权限与原因', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product, qty: 3);

      final audit = _commit(harness, sale.saleId, product.productId, qty: 2);

      final events = harness.store.eventsForDevice('device-test');
      final returnEvents = events
          .where((event) => event.type == 'return.committed')
          .toList();
      expect(returnEvents, hasLength(1));
      final payload = returnEvents.single.payload;
      expect(payload['return_id'], audit.returnId);
      expect(payload['original_sale_id'], sale.saleId);
      expect(payload['refund_method'], PaymentMethods.cash);
      expect(payload['operator_id'], '店员小王');
      expect(payload['authorized_by'], '店长');
      expect(payload['reason'], '客户退货');
      expect(payload['authorization_method'], 'manager_pin');
      final lines = payload['lines']! as List<Object?>;
      final line = lines.single! as Map<String, Object?>;
      expect(line['product_id'], product.productId);
      expect(line['stock_unit_id'], harness.stockUnitFor(product).stockUnitId);
      expect(line['qty'], 2);
      expect(line['unit_price'], 10);
      expect(line['discount'], 0);
      expect(audit.total, Money.fromYuan(20));

      final view = harness.returns.saleView(sale.saleId)!;
      expect(view.status, SaleReturnStatus.partiallyReturned);
      expect(view.returnedTotal, Money.fromYuan(20));
      expect(view.returns.single.reason, '客户退货');
      expect(view.returns.single.authorizedBy, '店长');
      expect(view.lines.single.returnedQty, 2);
      expect(view.lines.single.remainingQty, 1);
    });

    test('commitReturn 同事务写退货回库存 stock.moved 并回补库存', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct(initialStock: 5);
      final sale = harness.sell(product, qty: 2);

      expect(
        harness.products.stockForStockUnit(
          harness.stockUnitFor(product).stockUnitId,
        ),
        3,
      );

      final audit = _commit(harness, sale.saleId, product.productId, qty: 2);

      final events = harness.store.eventsForDevice('device-test');
      final returnIndex = events.indexWhere(
        (event) =>
            event.type == 'return.committed' &&
            event.payload['return_id'] == audit.returnId,
      );
      expect(returnIndex, greaterThanOrEqualTo(0));
      final returned = events[returnIndex + 1];
      expect(returned.type, 'stock.moved');
      final payload = returned.payload;
      expect(
        payload['stock_unit_id'],
        harness.stockUnitFor(product).stockUnitId,
      );
      expect(payload['direction'], 'in');
      expect(payload['qty'], 2);
      expect(payload['delta'], 2);
      expect(payload['reason'], '退货回库存');
      expect(payload['reference'], audit.returnId);
      expect(payload['operator_id'], '店员小王');
      expect(payload['authorized_by'], '店长');
      expect(
        harness.products.stockForStockUnit(
          harness.stockUnitFor(product).stockUnitId,
        ),
        5,
      );
    });

    test('原单事件不被修改，退货数量累计不得超过原单', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product, qty: 2);

      final first = _commit(harness, sale.saleId, product.productId, qty: 1);
      final second = _commit(harness, sale.saleId, product.productId, qty: 1);

      expect(first.returnId, isNot(second.returnId));
      expect(first.eventId, isNot(second.eventId));

      final events = harness.store.eventsForDevice('device-test');
      final saleEvents = events
          .where((event) => event.type == 'sale.committed')
          .toList();
      expect(saleEvents, hasLength(1));
      expect(saleEvents.single.payload['sale_id'], sale.saleId);
      expect(saleEvents.single.payload['total'], 20);

      final view = harness.returns.saleView(sale.saleId)!;
      expect(view.status, SaleReturnStatus.fullyReturned);
      expect(view.returns, hasLength(2));
      expect(view.returnedTotal, Money.fromYuan(20));

      expect(
        () => _commit(harness, sale.saleId, product.productId, qty: 1),
        throwsA(isA<ReturnsException>()),
      );
      expect(
        harness.store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'return.committed'),
        hasLength(2),
      );
    });

    test('部分退货按剩余数量比例分摊行折扣', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product, qty: 3, discount: Money.fromYuan(3));

      final audit = _commit(harness, sale.saleId, product.productId, qty: 1);

      expect(audit.lines.single.discount, Money.fromYuan(1));
      expect(audit.total, Money.fromYuan(9));
      final view = harness.returns.saleView(sale.saleId)!;
      expect(view.lines.single.remainingQty, 2);
      expect(view.lines.single.remainingDiscount, Money.fromYuan(2));
      expect(view.lines.single.remainingTotal, Money.fromYuan(18));
    });

    test('管理授权码错误或必填留痕缺失时拒绝退货', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product);

      expect(
        () => _commit(
          harness,
          sale.saleId,
          product.productId,
          qty: 1,
          pin: '0000',
        ),
        throwsA(
          predicate<ReturnsException>(
            (error) => error.message.contains('管理授权码'),
          ),
        ),
      );
      expect(
        () => _commit(
          harness,
          sale.saleId,
          product.productId,
          qty: 1,
          reason: '  ',
        ),
        throwsA(isA<ReturnsException>()),
      );
      expect(
        harness.store
            .eventsForDevice('device-test')
            .where((event) => event.type == 'return.committed'),
        isEmpty,
      );
    });

    test('已作废收银单不能再退货', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product);

      harness.returns.voidSale(
        saleId: sale.saleId,
        reason: '误操作',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      expect(
        () => _commit(harness, sale.saleId, product.productId, qty: 1),
        throwsA(isA<ReturnsException>()),
      );
    });
  });

  group('ReturnsRepository 冲正', () {
    test('作废收银单写入 sale.voided 并保留原因与权限信息', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final sale = harness.sell(product);

      final audit = harness.returns.voidSale(
        saleId: sale.saleId,
        reason: '收银员误操作',
        operatorId: '店员小王',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final voidEvents = harness.store
          .eventsForDevice('device-test')
          .where((event) => event.type == 'sale.voided')
          .toList();
      expect(voidEvents, hasLength(1));
      final payload = voidEvents.single.payload;
      expect(payload['sale_id'], sale.saleId);
      expect(payload['reason'], '收银员误操作');
      expect(payload['operator_id'], '店员小王');
      expect(payload['authorized_by'], '店长');
      expect(payload['authorization_method'], 'manager_pin');
      expect(audit.saleId, sale.saleId);

      final view = harness.returns.saleView(sale.saleId)!;
      expect(view.status, SaleReturnStatus.voided);
      expect(view.voidRecord!.reason, '收银员误操作');
      expect(view.canReturn, isFalse);
      expect(view.canVoid, isFalse);
    });

    test('同一收银单不能重复冲正，已退货收银单不能作废', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final firstSale = harness.sell(product);
      harness.returns.voidSale(
        saleId: firstSale.saleId,
        reason: '误操作',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(
        () => harness.returns.voidSale(
          saleId: firstSale.saleId,
          reason: '再次作废',
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsA(isA<ReturnsException>()),
      );

      final secondSale = harness.sell(
        harness.createProduct(sku: '690000000002', name: '雪碧'),
      );
      _commit(
        harness,
        secondSale.saleId,
        harness.returns
            .saleView(secondSale.saleId)!
            .lines
            .single
            .line
            .productId,
        qty: 1,
      );
      expect(
        () => harness.returns.voidSale(
          saleId: secondSale.saleId,
          reason: '作废',
          operatorId: '店员',
          authorizedBy: '店长',
          authorizationCode: '8888',
        ),
        throwsA(isA<ReturnsException>()),
      );
    });
  });

  group('ReturnsRepository 按行退货', () {
    test('同一商品多行按行退货不重复退款', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final CartDraft draft = harness.checkout.createDraft();
      final CartDraft populated = draft.copyWith(
        lines: <CheckoutLine>[
          CheckoutLine(
            productId: product.productId,
            stockUnitId: harness.stockUnitFor(product).stockUnitId,
            sku: product.sku,
            name: product.name,
            qty: 1,
            unitPrice: Money.fromYuan(10),
          ),
          CheckoutLine(
            productId: product.productId,
            stockUnitId: harness.stockUnitFor(product).stockUnitId,
            sku: product.sku,
            name: product.name,
            qty: 1,
            unitPrice: Money.fromYuan(10),
          ),
        ],
      );
      harness.checkout.saveDraft(populated);
      final CommitSaleResult sale = harness.checkout.commitSale(
        draft: populated,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(20),
          ),
        ],

        shiftId: 'shift-test',
      );

      final SaleReturnView initial = harness.returns.saleView(sale.saleId)!;
      expect(initial.lines, hasLength(2));
      final String firstLineId = initial.lines[0].lineId;
      final String secondLineId = initial.lines[1].lineId;
      expect(firstLineId, isNot(secondLineId));

      final ReturnAudit first = harness.returns.commitReturn(
        saleId: sale.saleId,
        quantities: <String, num>{firstLineId: 1},
        refundMethod: PaymentMethods.cash,
        reason: '客户退货',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(first.total, Money.fromYuan(10));
      final SaleReturnView afterFirst = harness.returns.saleView(sale.saleId)!;
      expect(
        afterFirst.lines.map((ReturnableLine line) => line.remainingQty),
        <num>[0, 1],
      );
      expect(afterFirst.status, SaleReturnStatus.partiallyReturned);

      final ReturnAudit second = harness.returns.commitReturn(
        saleId: sale.saleId,
        quantities: <String, num>{secondLineId: 1},
        refundMethod: PaymentMethods.cash,
        reason: '客户退货',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      expect(second.total, Money.fromYuan(10));
      final SaleReturnView afterBoth = harness.returns.saleView(sale.saleId)!;
      expect(
        afterBoth.lines.map((ReturnableLine line) => line.remainingQty),
        <num>[0, 0],
      );
      expect(afterBoth.status, SaleReturnStatus.fullyReturned);
      expect(
        afterBoth.lines.map((ReturnableLine line) => line.returnedQty),
        <num>[1, 1],
      );
    });

    test('旧事件无 line_id 时按原单同商品行顺序回退匹配', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      harness.store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'sale.committed',
        payload: <String, Object?>{
          'sale_id': 'legacy-sale-1',
          'lines': <Object?>[
            <String, Object?>{
              'product_id': product.productId,
              'sku': product.sku,
              'name': product.name,
              'qty': 1,
              'unit_price': 10,
              'discount': 0,
            },
            <String, Object?>{
              'product_id': product.productId,
              'sku': product.sku,
              'name': product.name,
              'qty': 1,
              'unit_price': 10,
              'discount': 0,
            },
          ],
          'payments': <Object?>[
            <String, Object?>{'method': 'cash', 'amount': 20},
          ],
          'total': 20,
          'operator_id': '店员',
          'shift_id': 'shift-x',
        },
      );
      harness.store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'return.committed',
        payload: <String, Object?>{
          'return_id': 'legacy-return-1',
          'original_sale_id': 'legacy-sale-1',
          'lines': <Object?>[
            <String, Object?>{
              'product_id': product.productId,
              'sku': product.sku,
              'name': product.name,
              'qty': 1,
              'unit_price': 10,
              'discount': 0,
            },
          ],
          'refund_method': 'cash',
          'operator_id': '店员',
        },
      );

      final SaleReturnView view = harness.returns.saleView('legacy-sale-1')!;
      expect(view.returns.single.legacy, isTrue);
      expect(view.lines.map((ReturnableLine line) => line.returnedQty), <num>[
        1,
        0,
      ]);
      expect(view.lines.map((ReturnableLine line) => line.remainingQty), <num>[
        0,
        1,
      ]);
    });
  });

  group('ReturnsRepository 列表', () {
    test('列表按收银时间倒序并展示退货状态', () {
      final harness = _Harness();
      addTearDown(harness.store.database.dispose);
      final product = harness.createProduct();
      final first = harness.sell(product);
      final second = harness.sell(product, operatorId: '店员2');

      final views = harness.returns.listSales();
      expect(views, hasLength(2));
      expect(views.first.sale.saleId, second.saleId);
      expect(views.last.sale.saleId, first.saleId);
      expect(views.first.status, SaleReturnStatus.returnable);
    });
  });
}
