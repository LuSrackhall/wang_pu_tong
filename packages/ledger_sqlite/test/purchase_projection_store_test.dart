import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String productId = 'p-1',
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': 'op-1',
};

Map<String, Object?> _purchase({
  String purchaseId = 'purchase-1',
  List<Map<String, Object?>> lines = const <Map<String, Object?>>[
    <String, Object?>{'stock_unit_id': 'su-1', 'qty': 12},
  ],
  int? totalPaidCents = 12345,
}) => <String, Object?>{
  'purchase_id': purchaseId,
  'lines': <Object?>[for (final line in lines) line],
  'total_paid_cents': totalPaidCents,
  'note': '进货单',
  'operator_id': 'op-1',
  'authorized_by': 'mgr-1',
};

void main() {
  late SqliteEventStore eventStore;

  setUp(() {
    eventStore = SqliteEventStore(sqlite3.openInMemory());
  });

  tearDown(() {
    eventStore.close();
  });

  test('projection_purchases 物化并计入库存（每行 +qty）', () {
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _created(stockUnitId: 'su-1'),
      now: DateTime.utc(2026, 4, 1, 9),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _created(stockUnitId: 'su-2', unit: '箱'),
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'purchase.received',
      payload: _purchase(
        lines: <Map<String, Object?>>[
          <String, Object?>{'stock_unit_id': 'su-1', 'qty': 12},
          <String, Object?>{'stock_unit_id': 'su-2', 'qty': 3},
        ],
      ),
      now: DateTime.utc(2026, 4, 1, 9, 2),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    expect(projectionStore.purchaseRows(), hasLength(1));
    expect(
      projectionStore.purchaseRow('purchase-1')!['total_paid_cents'],
      12345,
    );
    expect(projectionStore.purchaseRow('purchase-1')!['note'], '进货单');
    expect(projectionStore.purchaseRow('purchase-1')!['operator_id'], 'op-1');
    expect(
      projectionStore.purchaseRow('purchase-1')!['authorized_by'],
      'mgr-1',
    );
    expect(projectionStore.stockFor('su-1'), 12);
    expect(projectionStore.stockFor('su-2'), 3);
    expect(projectionStore.stockLevels(), <String, num>{'su-1': 12, 'su-2': 3});
  });

  test('total_paid_cents 可选缺省为 null', () {
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _created(),
      now: DateTime.utc(2026, 4, 1, 9),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'purchase.received',
      payload: _purchase(totalPaidCents: null),
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    expect(
      projectionStore.purchaseRow('purchase-1')!['total_paid_cents'],
      isNull,
    );
    expect(projectionStore.stockFor('su-1'), 12);
  });

  test('store.settings_updated 的 cost_accounting_enabled 默认 false', () {
    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();
    expect(projectionStore.projection.settings.costAccountingEnabled, isFalse);

    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'cost_accounting_enabled',
        'value': true,
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 4, 1, 9, 2),
    );
    projectionStore.refresh();
    expect(projectionStore.projection.settings.costAccountingEnabled, isTrue);
  });
}
