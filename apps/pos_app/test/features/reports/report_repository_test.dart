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
      expect(csvFiles, hasLength(7));
      expect(csvFiles['totals.csv'], contains('overall,115.00,10.00'));
      expect(
        repository.exportJson(),
        contains('"schema": "wang_pu_tong.reports.v1"'),
      );
    });

    test('loadReports 把 SqliteEventStore.gapRanges() 纳入同步差异清单', () {
      final database = openInMemoryLedgerDatabase();
      final SqliteEventStore store = SqliteEventStore(database);
      addTearDown(store.close);
      store.setMeta('store_id', 'store-1');
      store.setMeta('device_id', 'device-a');
      LedgerEvent movement(int seq) => LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: seq,
        type: 'stock.moved',
        payload: <String, Object?>{
          'movement_id': 'movement-$seq',
          'stock_unit_id': 'product-1',
          'direction': 'in',
          'qty': 1,
          'reason': 'test',
          'reference': '',
        },
        now: DateTime.utc(2026, 1, 1),
      );
      store.appendBatch(<LedgerEvent>[movement(1), movement(4)]);
      expect(store.gapRanges()['device-a']!.single.startSeq, 2);
      expect(store.gapRanges()['device-a']!.single.endSeq, 3);

      final ReportRepository repository = ReportRepository(
        eventStore: store,
        clock: () => DateTime.utc(2026, 1, 1),
        utcOffsetMinutes: 0,
      );
      final ReportBundle bundle = repository.loadReports();
      expect(bundle.syncDiscrepancies, hasLength(1));
      expect(bundle.syncDiscrepancies.single.deviceId, 'device-a');
      expect(bundle.syncDiscrepancies.single.startSeq, 2);
      expect(bundle.syncDiscrepancies.single.endSeq, 3);
      expect(bundle.syncDiscrepancies.single.missingCount, 2);
      expect(
        repository.exportCsvFiles()['sync_discrepancies.csv'],
        contains('device-a,2,3,2'),
      );
      expect(repository.exportJson(), contains('"sync_discrepancies"'));
    });
  });
}
