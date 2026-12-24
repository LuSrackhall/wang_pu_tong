import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/stock/application/stock_unit_pair_suggestion.dart';

StockUnitRecord _unit({
  required String id,
  required String productId,
  required String unit,
  bool active = true,
}) {
  return StockUnitRecord.fromJson(<String, Object?>{
    'stock_unit_id': id,
    'product_id': productId,
    'name': '测试商品',
    'category': '测试分类',
    'barcode': 'BC-$id',
    'unit': unit,
    'price_cents': 100,
    'active': active,
    'created_event_id': 'event-$id',
    'created_at': '2026-01-01T00:00:00.000Z',
    'has_creation': true,
  });
}

void main() {
  group('suggestStockUnitPairs', () {
    test('整箱/单瓶 → 建议「整箱 可拆成单瓶」', () {
      final suggestions = suggestStockUnitPairs('p1', <StockUnitRecord>[
        _unit(id: 'box', productId: 'p1', unit: '整箱'),
        _unit(id: 'bottle', productId: 'p1', unit: '单瓶'),
      ]);

      expect(suggestions, hasLength(1));
      expect(suggestions.single.sourceStockUnitId, 'box');
      expect(suggestions.single.targetStockUnitId, 'bottle');
      expect(suggestions.single.label, '整箱 可拆成单瓶');
    });

    test('无匹配 → 无建议', () {
      final suggestions = suggestStockUnitPairs('p1', <StockUnitRecord>[
        _unit(id: 'a', productId: 'p1', unit: '大号'),
        _unit(id: 'b', productId: 'p1', unit: '小号'),
      ]);

      expect(suggestions, isEmpty);
    });

    test('只匹配同商品 active 规格', () {
      final suggestions = suggestStockUnitPairs('p1', <StockUnitRecord>[
        _unit(id: 'box', productId: 'p1', unit: '整箱'),
        _unit(id: 'bottle', productId: 'p1', unit: '单瓶'),
        _unit(id: 'other', productId: 'p2', unit: '单瓶'),
        _unit(id: 'inactive', productId: 'p1', unit: '单瓶', active: false),
      ]);

      expect(suggestions, hasLength(1));
      expect(suggestions.single.sourceStockUnitId, 'box');
      expect(suggestions.single.targetStockUnitId, 'bottle');
    });
  });
}
