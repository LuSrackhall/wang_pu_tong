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
  _Harness(this.store) {
    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 3, 4, 9, 30),
    );
    checkout = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: products,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 3, 4, 9, 30),
    );
    returns = ReturnsRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 3, 4, 9, 30),
    );
  }

  final SqliteEventStore store;
  late final ProductRepository products;
  late final CheckoutRepository checkout;
  late final ReturnsRepository returns;
}

ProductRecord _createCigarette(_Harness h) {
  return h.products.createProductWithPackaging(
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

CheckoutLine _boxLine(_Harness h, ProductRecord product, {num qty = 2}) {
  final box = h.products
      .packagingForms(product.productId)
      .firstWhere((PackagingFormRecord f) => f.name == '盒');
  return CheckoutLine.fromForm(
    product,
    box,
    qty: qty,
    leafQtySnapshot: h.products.leafQtyOf(box.formId)!,
    formPathSnapshot: h.products.formPath(box.formId),
  );
}

void main() {
  test('退货按原行形态快照：部分退同形态，leaf_qty = 退货数×leaf_qty_snapshot', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    final h = _Harness(store);
    addTearDown(store.database.dispose);
    final product = _createCigarette(h);
    final line = _boxLine(h, product, qty: 2);
    final draft = h.checkout.createDraft().copyWith(
      lines: <CheckoutLine>[line],
    );
    h.checkout.saveDraft(draft);
    h.checkout.commitSale(
      draft: draft,
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(
          method: PaymentMethods.cash,
          amount: Money.fromYuan(140),
        ),
      ],
      shiftId: 'shift-1',
    );

    final view = h.returns.saleView(draft.saleId)!;
    final returnable = view.lines.single;
    final audit = h.returns.commitReturn(
      saleId: draft.saleId,
      quantities: <String, num>{returnable.lineId: 1},
      refundMethod: PaymentMethods.cash,
      reason: '客户退货',
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    expect(audit.lines, hasLength(1));
    final returned = audit.lines.single;
    expect(returned.formId, isNotNull);
    expect(returned.formNameSnapshot, '盒');
    expect(returned.formPathSnapshot, <String>['条', '盒']);
    expect(returned.leafQtySnapshot, 20);
    expect(returned.leafQty, 20, reason: '部分退 1 盒 = 1×20 叶件，不是原行总量 40');
    expect(saleLineDisplayName(returned), '中华·盒');

    final event = store
        .eventsForDevice('device-test')
        .lastWhere((LedgerEvent e) => e.type == 'return.committed');
    final payloadLine =
        (event.payload['lines']! as List<Object?>).single!
            as Map<String, Object?>;
    expect(payloadLine['form_id'], returned.formId);
    expect(payloadLine['form_name_snapshot'], '盒');
    expect(payloadLine['form_path_snapshot'], <String>['条', '盒']);
    expect(payloadLine['leaf_qty_snapshot'], 20);
    expect(payloadLine['leaf_qty'], 20);
  });

  test('改结构后按原行快照退货：用旧快照，不按当前结构重算', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    final h = _Harness(store);
    addTearDown(store.database.dispose);
    final product = _createCigarette(h);
    final line = _boxLine(h, product, qty: 1);
    final draft = h.checkout.createDraft().copyWith(
      lines: <CheckoutLine>[line],
    );
    h.checkout.saveDraft(draft);
    h.checkout.commitSale(
      draft: draft,
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(
          method: PaymentMethods.cash,
          amount: Money.fromYuan(70),
        ),
      ],
      shiftId: 'shift-1',
    );

    // 卖完之后把 盒→支 的 qty 从 20 改成 10。
    final edge = h.products
        .packagingEdges(product.productId)
        .firstWhere((PackagingEdgeRecord e) => e.qty == 20);
    h.products.updatePackagingEdge(edgeId: edge.edgeId, qty: 10);

    final view = h.returns.saleView(draft.saleId)!;
    final returnable = view.lines.single;
    final audit = h.returns.commitReturn(
      saleId: draft.saleId,
      quantities: <String, num>{returnable.lineId: 1},
      refundMethod: PaymentMethods.cash,
      reason: '客户退货',
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    expect(audit.lines.single.leafQtySnapshot, 20);
    expect(audit.lines.single.leafQty, 20);
  });
}
