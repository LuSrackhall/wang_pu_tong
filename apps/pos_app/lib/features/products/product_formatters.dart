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

/// 包装树的链式摘要（如「1 条 = 10 盒 = 200 支」）。
///
/// 只在单根单链（每级只有一个子形态）时返回；结构异常返回 null。
String? formatPackagingChain(
  List<PackagingFormRecord> forms,
  List<PackagingEdgeRecord> edges,
) {
  if (forms.isEmpty) {
    return null;
  }
  final byId = <String, PackagingFormRecord>{
    for (final form in forms) form.formId: form,
  };
  final activeEdges = edges
      .where((edge) => !edge.removed)
      .where(
        (edge) =>
            byId.containsKey(edge.parentFormId) &&
            byId.containsKey(edge.childFormId),
      )
      .toList();
  final hasIncoming = <String>{
    for (final edge in activeEdges) edge.childFormId,
  };
  final roots = forms
      .where((form) => !hasIncoming.contains(form.formId))
      .toList();
  if (roots.length != 1) {
    return null;
  }
  final parts = <String>['1 ${roots.single.name}'];
  var current = roots.single;
  var count = 1;
  for (var guard = 0; guard < 100; guard++) {
    final children = activeEdges
        .where((edge) => edge.parentFormId == current.formId)
        .toList();
    if (children.isEmpty) {
      break;
    }
    if (children.length != 1) {
      return null;
    }
    final edge = children.single;
    count *= edge.qty;
    final child = byId[edge.childFormId];
    if (child == null) {
      return null;
    }
    parts.add('$count ${child.name}');
    current = child;
  }
  return parts.join(' = ');
}

/// 是否为叶节点（没有未移除的子边）。
bool isLeafPackagingForm(String formId, List<PackagingEdgeRecord> edges) {
  return !edges.any((edge) => !edge.removed && edge.parentFormId == formId);
}
