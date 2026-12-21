import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('InventoryProjection 盘点 delta', () {
    test('payload delta 优先于按当前库存重算', () {
      final projection = InventoryProjection(
        initialStock: <String, num>{'p1': 10},
      );
      projection.apply(
        LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'stock.moved',
          payload: <String, Object?>{
            'movement_id': 'm1',
            'stock_unit_id': 'p1',
            'direction': 'adjust',
            'qty': 4,
            'delta': -6,
            'reason': '盘点',
            'reference': '',
          },
          hlc: Hlc(physical: 1, logical: 0, deviceId: 'device-a'),
        ),
      );

      expect(projection.stockFor('p1'), 4);
      expect(projection.movementsFor('p1').single.delta, -6);
    });

    test('旧事件无 delta 时保留 qty - 当前库存回退', () {
      final projection = InventoryProjection(
        initialStock: <String, num>{'p1': 10},
      );
      projection.apply(
        LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'stock.moved',
          payload: <String, Object?>{
            'movement_id': 'm1',
            'stock_unit_id': 'p1',
            'direction': 'adjust',
            'qty': 7,
            'reason': '盘点',
            'reference': '',
          },
          hlc: Hlc(physical: 1, logical: 0, deviceId: 'device-a'),
        ),
      );

      expect(projection.stockFor('p1'), 7);
      expect(projection.movementsFor('p1').single.delta, -3);
    });
  });
}
