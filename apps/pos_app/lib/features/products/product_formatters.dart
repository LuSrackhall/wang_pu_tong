import 'package:ledger_core/ledger_core.dart';

/// 金额展示：两位小数并带人民币符号。
String formatMoney(Money value) => '¥${value.toStringAsFixed(2)}';

/// 时间展示：本地时区 `yyyy-MM-dd HH:mm`。
String formatDateTime(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
