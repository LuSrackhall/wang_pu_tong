import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/reports/data/report_repository.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';

import 'report_test_fixtures.dart';

void main() {
  group('ReportRepository', () {
    test('从 SQLite 事件账本重建报表且与事件投影一致', () {
      final database = openInMemoryLedgerDatabase();
      final SqliteEventStore store = SqliteEventStore(database);
      addTearDown(store.close);
      final int inserted = store.appendBatch(buildFixtureEvents());
      expect(inserted, 8);

      final ReportRepository repository = ReportRepository(
        eventStore: store,
        clock: () => DateTime.utc(2026, 12, 13, 12),
        utcOffsetMinutes: 0,
      );
      final ReportBundle bundle = repository.loadReports();

      final LedgerProjection projection = LedgerProjection.rebuild(
        store.eventsByHlc(limit: 1000),
      );
      expect(bundle.eventCount, 8);
      expect(bundle.totals.grossSales, projection.sales.summary.grossSales);
      expect(bundle.totals.returnsTotal, projection.sales.summary.returnsTotal);
      expect(bundle.totals.voidsTotal, projection.sales.summary.voidsTotal);
      expect(bundle.totals.netSales, projection.sales.summary.netSales);
      expect(
        bundle.totals.paymentTotals,
        projection.sales.summary.paymentTotals,
      );
      expect(bundle.dailyReports, hasLength(2));
      expect(bundle.shiftReports, hasLength(2));
      expect(bundle.deviceReports, hasLength(2));
      expect(bundle.discrepancies, hasLength(1));

      final Map<String, String> csvFiles = repository.exportCsvFiles();
      expect(csvFiles, hasLength(6));
      expect(csvFiles['totals.csv'], contains('overall,115.00,10.00'));
      expect(
        repository.exportJson(),
        contains('"schema": "wang_pu_tong.reports.v1"'),
      );
    });
  });
}
