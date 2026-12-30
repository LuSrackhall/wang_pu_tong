import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'name': name,
  'category': category,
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
    expect(
      projectionStore
          .stockUnitRows()
          .map((row) => row['stock_unit_id'])
          .toList(),
      <String>['su-1', 'su-2'],
    );
    expect(projectionStore.stockUnitsByBarcode('6901234567890'), hasLength(2));
  });

  test('group_id 随 stock.unit.group.joined/left 物化到 SQLite 投影行', () {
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
      type: 'stock.unit.group.joined',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'group_id': 'group-1',
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();
    expect(projectionStore.stockUnitRow('su-1')!['group_id'], 'group-1');

    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.group.left',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'group_id': 'group-1',
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 4, 1, 9, 2),
    );
    projectionStore.rebuild();
    expect(projectionStore.stockUnitRow('su-1')!['group_id'], isNull);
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

  test('projection_stock_unpacks 物化并计入库存（源 −1、目标 +actual_qty）', () {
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
    for (final String stockUnitId in <String>['su-1', 'su-2']) {
      eventStore.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.unit.group.joined',
        payload: <String, Object?>{
          'stock_unit_id': stockUnitId,
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        now: DateTime.utc(2026, 4, 1, 9, 2),
      );
    }
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.pair.created',
      payload: <String, Object?>{
        'pair_id': 'pair-1',
        'source_stock_unit_id': 'su-2',
        'target_stock_unit_id': 'su-1',
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 4, 1, 9, 3),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _moved('m1', 'su-2', 'in', 1),
      now: DateTime.utc(2026, 4, 1, 9, 4),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unpacked',
      payload: <String, Object?>{
        'unpack_id': 'unpack-1',
        'source_stock_unit_id': 'su-2',
        'target_stock_unit_id': 'su-1',
        'actual_qty': 3,
        'operator_id': 'op-1',
        'authorized_by': 'mgr-1',
        'note': '',
      },
      now: DateTime.utc(2026, 4, 1, 9, 4),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    expect(projectionStore.stockFor('su-2'), 0);
    expect(projectionStore.stockFor('su-1'), 3);
    expect(projectionStore.stockLevels(), <String, num>{'su-2': 0, 'su-1': 3});
    final rows = projectionStore.stockUnpackRows();
    expect(rows, hasLength(1));
    expect(rows.single['unpack_id'], 'unpack-1');
    expect(rows.single['source_stock_unit_id'], 'su-2');
    expect(rows.single['target_stock_unit_id'], 'su-1');
    expect(rows.single['actual_qty'], 3);
    expect(rows.single['operator_id'], 'op-1');
    expect(rows.single['authorized_by'], 'mgr-1');
    expect(projectionStore.stockUnpacksFor('su-2'), hasLength(1));
  });

  test('projection_stock_unit_deleted 墓碑行物化、查询与 rebuild/restore 一致', () {
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _created(),
      now: DateTime.utc(2026, 4, 1, 9),
    );
    final deleted = eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.deleted',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'reason': '误建/录入错误',
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 4, 1, 9, 1),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild();

    final rows = projectionStore.stockUnitDeletedRows();
    expect(rows, hasLength(1));
    expect(rows.single['stock_unit_id'], 'su-1');
    expect(rows.single['reason'], '误建/录入错误');
    expect(rows.single['deleted_event_id'], deleted.eventId);
    expect(rows.single['hlc_physical'], deleted.hlc.physical);
    expect(rows.single['barcode'], '6901234567890');
    expect(rows.single['unit'], '瓶');

    expect(projectionStore.stockUnitRow('su-1'), isNull);
    expect(projectionStore.stockUnitRows(), isEmpty);

    final tables = eventStore.database
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name'] as String)
        .toSet();
    expect(tables, contains('projection_stock_unit_deleted'));
    expect(tables, isNot(contains('projection_product_deleted')));

    projectionStore.rebuild();
    expect(projectionStore.stockUnitDeletedRows(), rows);
    final restoredStore = SqliteProjectionStore(eventStore);
    restoredStore.restore();
    expect(restoredStore.stockUnitDeletedRows(), rows);
    expect(restoredStore.stockUnitRow('su-1'), isNull);
  });
}
