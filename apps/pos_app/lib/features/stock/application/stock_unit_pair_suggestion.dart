import 'package:ledger_core/ledger_core.dart';

/// 同款组 active 规格的拆箱搭配建议。
class StockUnitPairSuggestion {
  const StockUnitPairSuggestion({
    required this.sourceStockUnitId,
    required this.targetStockUnitId,
    required this.label,
  });

  final String sourceStockUnitId;
  final String targetStockUnitId;
  final String label;
}

const List<String> _sourceUnitMarkers = <String>['箱', '盒', '包', '袋'];
const List<String> _targetUnitMarkers = <String>['瓶', '支', '条', '个', '件', '罐'];

bool _containsAny(String text, List<String> markers) {
  for (final String marker in markers) {
    if (text.contains(marker)) {
      return true;
    }
  }
  return false;
}

bool _isSourceUnit(String unit) => _containsAny(unit, _sourceUnitMarkers);

bool _isTargetUnit(String unit) => _containsAny(unit, _targetUnitMarkers);

/// 按同款组（[groupId]）active 规格的 `unit` 文本给出拆箱搭配建议（不做数量换算）。
///
/// [excludedPairs] 元素为规范化 `'$sourceStockUnitId>$targetStockUnitId'`，
/// 命中的方向不再产出建议。未入组（[groupId] 为 null）不产出建议。
List<StockUnitPairSuggestion> suggestStockUnitPairs(
  String? groupId,
  List<StockUnitRecord> units, {
  Set<String> excludedPairs = const <String>{},
}) {
  if (groupId == null) {
    return const <StockUnitPairSuggestion>[];
  }
  final List<StockUnitRecord> candidates = units
      .where((StockUnitRecord unit) => unit.groupId == groupId && unit.active)
      .toList();
  final List<StockUnitPairSuggestion> suggestions = <StockUnitPairSuggestion>[];
  for (int i = 0; i < candidates.length; i++) {
    for (int j = i + 1; j < candidates.length; j++) {
      final StockUnitRecord first = candidates[i];
      final StockUnitRecord second = candidates[j];
      StockUnitRecord? source;
      StockUnitRecord? target;
      if (_isSourceUnit(first.unit) && _isTargetUnit(second.unit)) {
        source = first;
        target = second;
      } else if (_isSourceUnit(second.unit) && _isTargetUnit(first.unit)) {
        source = second;
        target = first;
      }
      if (source == null || target == null) {
        continue;
      }
      if (excludedPairs.contains(
        '${source.stockUnitId}>${target.stockUnitId}',
      )) {
        continue;
      }
      suggestions.add(
        StockUnitPairSuggestion(
          sourceStockUnitId: source.stockUnitId,
          targetStockUnitId: target.stockUnitId,
          label: '${source.unit} 可拆成${target.unit}',
        ),
      );
    }
  }
  return suggestions;
}
