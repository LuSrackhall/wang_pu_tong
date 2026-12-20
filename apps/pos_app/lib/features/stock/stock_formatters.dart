import 'package:ledger_core/ledger_core.dart';

import 'data/stock_repository.dart';

/// 混合展示文案：只列非零格，如「3 条 1 盒 15 支」。
String formatPackagingBreakdown(List<PackagingQtyBreakdown> breakdown) {
  final List<String> parts = <String>[
    for (final PackagingQtyBreakdown part in breakdown)
      if (part.qty > 0) '${part.qty} ${part.name}',
  ];
  return parts.join(' ');
}

/// 数量展示：整数不带小数，小数原样保留。
String formatQuantity(num value) {
  if (value == value.roundToDouble()) {
    return value.round().toString();
  }
  return value.toString();
}

/// 带符号的数量变化：正数显式加 `+`。
String formatSignedQuantity(num value) {
  if (value > 0) {
    return '+${formatQuantity(value)}';
  }
  return formatQuantity(value);
}

/// 时间展示：本地时区 `yyyy-MM-dd HH:mm`。
String formatStockDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// 事件 `direction` 的界面展示名称。
String stockDirectionLabel(String wireName) {
  return StockDirection.tryParse(wireName)?.label ?? wireName;
}
