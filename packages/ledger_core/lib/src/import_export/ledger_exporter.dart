import '../event.dart';
import 'ledger_export_bundle.dart';

/// 从事件集合生成账本导出包。
///
/// 支持全量导出与按 [DomainEvent.occurredAt] 的时间范围导出；时间范围两端
/// 均为闭区间。导出结果按 HLC 全序排序并做 `event_id` 幂等去重，保证同一
/// 事件集合得到相同内容哈希。
final class LedgerExporter {
  const LedgerExporter({required this.storeId, this.deviceId});

  /// 导出所属店铺 ID；所有事件必须属于该店铺。
  final String storeId;

  /// 生成导出文件的设备 ID，仅作审计信息。
  final String? deviceId;

  /// 导出 [events]。
  ///
  /// [from]/[to] 为空表示该侧不设限；两者同时给出时 [from] 不得晚于
  /// [to]。[exportedAt] 仅用于确定性测试，生产调用应省略。
  LedgerExportBundle export(
    Iterable<DomainEvent> events, {
    DateTime? from,
    DateTime? to,
    DateTime? exportedAt,
  }) {
    if (from != null && to != null && from.toUtc().isAfter(to.toUtc())) {
      throw ArgumentError('from must not be after to');
    }
    final filtered = <DomainEvent>[
      for (final event in events)
        if (_isInRange(event, from: from, to: to)) event,
    ];
    return LedgerExportBundle.create(
      storeId: storeId,
      deviceId: deviceId,
      events: filtered,
      exportedAt: exportedAt,
      rangeFrom: from,
      rangeTo: to,
    );
  }

  bool _isInRange(
    DomainEvent event, {
    required DateTime? from,
    required DateTime? to,
  }) {
    final occurredAt = event.occurredAt.toUtc();
    if (from != null && occurredAt.isBefore(from.toUtc())) {
      return false;
    }
    if (to != null && occurredAt.isAfter(to.toUtc())) {
      return false;
    }
    return true;
  }
}
