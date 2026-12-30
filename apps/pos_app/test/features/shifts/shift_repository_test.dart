import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';

Map<String, Object?> _salePayload({
  required String saleId,
  required String shiftId,
  required String method,
  required num amount,
}) => <String, Object?>{
  'sale_id': saleId,
  'lines': <Object?>[
    <String, Object?>{
      'stock_unit_id': 'p1',
      'sku': 'SKU-p1',
      'name': '商品',
      'qty': 1,
      'unit_price': amount,
      'discount': 0,
    },
  ],
  'payments': <Object?>[
    <String, Object?>{'method': method, 'amount': amount},
  ],
  'total': amount,
  'operator_id': '店员',
  'shift_id': shiftId,
};

Map<String, Object?> _returnPayload({
  required String returnId,
  required String saleId,
  required String method,
  required num amount,
}) => <String, Object?>{
  'return_id': returnId,
  'original_sale_id': saleId,
  'lines': <Object?>[
    <String, Object?>{
      'stock_unit_id': 'p1',
      'sku': 'SKU-p1',
      'name': '商品',
      'qty': 1,
      'unit_price': amount,
      'discount': 0,
    },
  ],
  'refund_method': method,
  'operator_id': '店员',
};

void main() {
  late SqliteEventStore store;
  late ShiftRepository shifts;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    shifts = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 5, 1, 9),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  test('开班写入 shift.opened 事件并成为当前班次', () {
    final shift = shifts.openShift(
      operatorId: '店员小王',
      openingCash: Money.fromYuan(100),
    );

    final event = store
        .eventsForDevice('device-test')
        .singleWhere((event) => event.type == 'shift.opened');
    expect(event.payload['shift_id'], shift.shiftId);
    expect(event.payload['operator_id'], '店员小王');
    expect(event.payload['opening_cash'], 100);
    expect(shifts.currentOpenShift()!.shiftId, shift.shiftId);
    expect(shifts.listShifts(), hasLength(1));
  });

  test('重复开班被拒绝且不写事件', () {
    shifts.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    expect(
      () => shifts.openShift(operatorId: '店员', openingCash: Money.fromYuan(0)),
      throwsA(isA<ShiftException>()),
    );
    expect(
      store
          .eventsForDevice('device-test')
          .where((event) => event.type == 'shift.opened'),
      hasLength(1),
    );
  });

  test('无班次或重复关班被拒绝', () {
    expect(
      () =>
          shifts.closeShift(shiftId: 'missing', closingCash: Money.fromYuan(0)),
      throwsA(isA<ShiftException>()),
    );
    final shift = shifts.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(10),
    );
    shifts.closeShift(shiftId: shift.shiftId, closingCash: Money.fromYuan(10));
    expect(shifts.currentOpenShift(), isNull);
    expect(
      () => shifts.closeShift(
        shiftId: shift.shiftId,
        closingCash: Money.fromYuan(10),
      ),
      throwsA(isA<ShiftException>()),
    );
  });

  test('关班计算应有现金与现金差异，非现金不进入现金汇总', () {
    final shift = shifts.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    store.appendNew(
      storeId: 'store-test',
      deviceId: 'device-test',
      type: 'sale.committed',
      payload: _salePayload(
        saleId: 'sale-cash',
        shiftId: shift.shiftId,
        method: 'cash',
        amount: 30,
      ),
    );
    store.appendNew(
      storeId: 'store-test',
      deviceId: 'device-test',
      type: 'sale.committed',
      payload: _salePayload(
        saleId: 'sale-wechat',
        shiftId: shift.shiftId,
        method: 'wechat',
        amount: 20,
      ),
    );
    store.appendNew(
      storeId: 'store-test',
      deviceId: 'device-test',
      type: 'return.committed',
      payload: _returnPayload(
        returnId: 'return-cash',
        saleId: 'sale-cash',
        method: 'cash',
        amount: 10,
      ),
    );

    expect(shifts.expectedCashFor(shift.shiftId), Money.fromYuan(120));
    final closed = shifts.closeShift(
      shiftId: shift.shiftId,
      closingCash: Money.fromYuan(125),
    );
    expect(closed.closed, isTrue);
    expect(closed.reportedExpectedCash, Money.fromYuan(120));
    expect(closed.closingCash, Money.fromYuan(125));
    expect(closed.reportedVariance, Money.fromYuan(5));

    final event = store
        .eventsForDevice('device-test')
        .singleWhere((event) => event.type == 'shift.closed');
    expect(event.payload['expected_cash'], 120);
    expect(event.payload['closing_cash'], 125);
    expect(event.payload['variance'], 5);
    expect(event.payload.containsKey('variance_reason'), isFalse);
  });

  test('购物车有未结商品时拒绝关班', () {
    final shift = shifts.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    final checkoutStore = CheckoutLocalStore(store.database);
    checkoutStore.save(
      CartDraft(
        draftId: 'draft-1',
        saleId: 'sale-1',
        status: DraftStatus.active,
        note: '',
        createdAt: DateTime.utc(2026, 5, 1, 9),
        updatedAt: DateTime.utc(2026, 5, 1, 9),
        lines: const <CheckoutLine>[
          CheckoutLine(
            stockUnitId: 'p1',
            sku: 'SKU-1',
            name: '可口可乐',
            qty: 1,
            unitPrice: Money.cents(350),
          ),
        ],
      ),
    );

    expect(
      () => shifts.closeShift(
        shiftId: shift.shiftId,
        closingCash: Money.fromYuan(100),
      ),
      throwsA(isA<ShiftException>()),
    );
    expect(shifts.currentOpenShift()!.shiftId, shift.shiftId);
    expect(
      store
          .eventsForDevice('device-test')
          .where((event) => event.type == 'shift.closed'),
      isEmpty,
    );
  });

  test('关班现金差异可记录差异原因', () {
    final shift = shifts.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );

    final closed = shifts.closeShift(
      shiftId: shift.shiftId,
      closingCash: Money.fromYuan(95),
      varianceReason: '  找零误差  ',
    );

    expect(closed.reportedVariance, Money.fromYuan(-5));
    final event = store
        .eventsForDevice('device-test')
        .singleWhere((event) => event.type == 'shift.closed');
    expect(event.payload['variance_reason'], '找零误差');
  });
}
