import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/report_builder.dart';
import '../domain/report_exporter.dart';
import '../domain/report_models.dart';

/// 报表数据源接口，便于界面测试注入内存假数据。
abstract class ReportDataSource {
  ReportBundle loadReports();

  String exportJson();

  Map<String, String> exportCsvFiles();
}

/// 基于本地 SQLite 事件账本生成报表。
///
/// 报表始终从事件账本全量重建投影，事件账本是唯一权威数据源；不使用可变
/// 汇总字段，因此报表数字与事件投影一致。
class ReportRepository implements ReportDataSource {
  ReportRepository({
    required SqliteEventStore eventStore,
    DateTime Function()? clock,
    int? utcOffsetMinutes,
  }) : _eventStore = eventStore,
       _clock = clock ?? DateTime.now,
       _utcOffsetMinutes = utcOffsetMinutes;

  /// 打开应用支持目录下的默认账本 `wang_pu_tong_ledger.db`。
  static Future<ReportRepository> openDefault({
    DateTime Function()? clock,
  }) async {
    final directory = await getApplicationSupportDirectory();
    final database = openLedgerDatabase(
      '${directory.path}/wang_pu_tong_ledger.db',
    );
    return ReportRepository(
      eventStore: SqliteEventStore(database),
      clock: clock,
    );
  }

  final SqliteEventStore _eventStore;
  final DateTime Function() _clock;
  final int? _utcOffsetMinutes;

  @override
  ReportBundle loadReports() {
    final List<LedgerEvent> events = _readAllEvents();
    final LedgerProjection projection = LedgerProjection.rebuild(events);
    final DateTime now = _clock();
    final LedgerReportBuilder builder = LedgerReportBuilder(
      utcOffsetMinutes: _utcOffsetMinutes ?? now.timeZoneOffset.inMinutes,
    );
    return builder.build(
      projection: projection,
      events: events,
      syncGaps: _eventStore.gapRanges(),
      generatedAt: now,
    );
  }

  @override
  String exportJson() => const ReportExporter().encodeJson(loadReports());

  @override
  Map<String, String> exportCsvFiles() =>
      const ReportExporter().exportCsvFiles(loadReports());

  /// 关闭底层 SQLite 连接；仅在使用 [openDefault] 打开时由调用方负责。
  void close() => _eventStore.close();

  List<LedgerEvent> _readAllEvents() {
    final List<LedgerEvent> events = <LedgerEvent>[];
    Hlc? cursor;
    const int pageSize = 1000;
    while (true) {
      final List<LedgerEvent> page = _eventStore.eventsByHlc(
        after: cursor,
        limit: pageSize,
      );
      events.addAll(page);
      if (page.length < pageSize) {
        break;
      }
      cursor = page.last.hlc;
    }
    return events;
  }
}
