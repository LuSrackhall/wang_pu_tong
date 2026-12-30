import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/stock/application/stock_unit_pair_suggestion.dart';

StockUnitRecord _unit({
  required String id,
  required String? groupId,
  required String unit,
  bool active = true,
}) {
  return StockUnitRecord.fromJson(<String, Object?>{
    'stock_unit_id': id,
    'group_id': groupId,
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
      final suggestions = suggestStockUnitPairs('g1', <StockUnitRecord>[
        _unit(id: 'box', groupId: 'g1', unit: '整箱'),
        _unit(id: 'bottle', groupId: 'g1', unit: '单瓶'),
      ]);

      expect(suggestions, hasLength(1));
      expect(suggestions.single.sourceStockUnitId, 'box');
      expect(suggestions.single.targetStockUnitId, 'bottle');
      expect(suggestions.single.label, '整箱 可拆成单瓶');
    });

    test('未入组（groupId 为 null）→ 无建议', () {
      final suggestions = suggestStockUnitPairs(null, <StockUnitRecord>[
        _unit(id: 'box', groupId: null, unit: '整箱'),
        _unit(id: 'bottle', groupId: null, unit: '单瓶'),
      ]);

      expect(suggestions, isEmpty);
    });

    test('无匹配 → 无建议', () {
      final suggestions = suggestStockUnitPairs('g1', <StockUnitRecord>[
        _unit(id: 'a', groupId: 'g1', unit: '大号'),
        _unit(id: 'b', groupId: 'g1', unit: '小号'),
      ]);

      expect(suggestions, isEmpty);
    });

    test('只匹配同款组 active 规格', () {
      final suggestions = suggestStockUnitPairs('g1', <StockUnitRecord>[
        _unit(id: 'box', groupId: 'g1', unit: '整箱'),
        _unit(id: 'bottle', groupId: 'g1', unit: '单瓶'),
        _unit(id: 'other', groupId: 'g2', unit: '单瓶'),
        _unit(id: 'inactive', groupId: 'g1', unit: '单瓶', active: false),
      ]);

      expect(suggestions, hasLength(1));
      expect(suggestions.single.sourceStockUnitId, 'box');
      expect(suggestions.single.targetStockUnitId, 'bottle');
    });

    test('移除 A→B 后不再产出建议，但不抑制 A→C 建议', () {
      final List<StockUnitRecord> units = <StockUnitRecord>[
        _unit(id: 'box', groupId: 'g1', unit: '整箱'),
        _unit(id: 'bottle', groupId: 'g1', unit: '单瓶'),
        _unit(id: 'can', groupId: 'g1', unit: '罐'),
      ];

      final List<StockUnitPairSuggestion> suggestions = suggestStockUnitPairs(
        'g1',
        units,
        excludedPairs: <String>{'box>bottle'},
      );

      expect(suggestions, hasLength(1));
      expect(suggestions.single.sourceStockUnitId, 'box');
      expect(suggestions.single.targetStockUnitId, 'can');
      expect(suggestions.single.label, '整箱 可拆成罐');
    });

    test('excludedPairs 仅按方向排除，不影响反向建议', () {
      final List<StockUnitRecord> units = <StockUnitRecord>[
        _unit(id: 'box', groupId: 'g1', unit: '整箱'),
        _unit(id: 'bottle', groupId: 'g1', unit: '单瓶'),
      ];

      expect(
        suggestStockUnitPairs(
          'g1',
          units,
          excludedPairs: <String>{'box>bottle'},
        ),
        isEmpty,
      );
      expect(
        suggestStockUnitPairs(
          'g1',
          units,
          excludedPairs: <String>{'bottle>box'},
        ),
        hasLength(1),
      );
    });
  });
}
