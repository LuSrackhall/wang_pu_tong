import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String productId = 'p-1',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': 'op-1',
};

Map<String, Object?> _moved(
  String movementId,
  String stockUnitId,
  String direction,
  num qty,
) => <String, Object?>{
  'movement_id': movementId,
  'stock_unit_id': stockUnitId,
  'direction': direction,
  'qty': qty,
  'reason': 'test',
  'reference': 'ref-$movementId',
};

void main() {
  late SqliteEventStore eventStore;

  setUp(() {
    eventStore = SqliteEventStore(sqlite3.openInMemory());
  });

  tearDown(() {
    eventStore.close();
  });

  test('projection_stock_units / projection_stock_unit_pairs 物化与查询', () {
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
      type: 'stock.unit.created',
      payload: _created(stockUnitId: 'su-2', unit: '箱'),
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    expect(projectionStore.stockUnitRow('su-1')!['barcode'], '6901234567890');
    expect(projectionStore.stockUnitRow('su-1')!['price_cents'], 350);
    expect(projectionStore.stockUnitRows(), hasLength(2));
    expect(projectionStore.stockUnitsForProduct('p-1'), hasLength(2));
    expect(projectionStore.stockUnitsByBarcode('6901234567890'), hasLength(1));
  });

  test('stock.moved 按 stock_unit_id 记库存流水与当前库存', () {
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
      type: 'stock.moved',
      payload: _moved('m1', 'su-1', 'in', 5),
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    expect(projectionStore.stockFor('su-1'), 5);
    expect(projectionStore.stockLevels(), <String, num>{'su-1': 5});
    expect(projectionStore.stockMovements('su-1'), hasLength(1));
  });
}
