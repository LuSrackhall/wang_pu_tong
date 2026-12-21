import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/reports/data/report_export_service.dart';
import 'package:pos_app/features/reports/domain/report_exporter.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';

import 'report_test_fixtures.dart';

void main() {
  group('ReportExporter', () {
    test('CSV 文件包含日结、班结、设备、支付方式与差异清单', () {
      final ReportBundle bundle = buildFixtureBundle();
      final Map<String, String> files = const ReportExporter().exportCsvFiles(
        bundle,
      );

      expect(
        files.keys,
        containsAll(<String>[
          'totals.csv',
          'daily.csv',
          'shifts.csv',
          'devices.csv',
          'payments.csv',
          'discrepancies.csv',
          'sync_discrepancies.csv',
          'packaging_sales.csv',
          'packaging_sales_totals.csv',
          'inventory_summary.csv',
        ]),
      );
      expect(files, hasLength(10));
      expect(files['totals.csv']!.startsWith('﻿'), isTrue);
      expect(
        files['totals.csv'],
        contains('overall,115.00,10.00,25.00,80.00,3,1,1'),
      );
      expect(
        files['daily.csv'],
        contains('2026-12-12,75.00,10.00,25.00,40.00,2,1,1'),
      );
      expect(
        files['shifts.csv'],
        contains(
          'shift-1,alice,closed,2026-12-12T08:00:00.000Z,'
          '2026-12-12T18:00:00.000Z,100.00,75.00,10.00,25.00,40.00,'
          '2,1,1,120.00,115.00,-5.00,120.00,-5.00',
        ),
      );
      expect(files['shifts.csv'], contains('shift-2,bob,open,'));
      expect(
        files['devices.csv'],
        contains('device-a,75.00,0.00,25.00,50.00,2,0,1'),
      );
      expect(files['payments.csv'], contains('overall,all,cash,20.00'));
      expect(files['payments.csv'], contains('device,device-b,card,40.00'));
      expect(
        files['discrepancies.csv'],
        contains('shift_cash_variance,warning,shift-1,班结现金差异'),
      );
    });

    test('CSV 同步差异清单输出设备与序号缺口', () {
      final ReportBundle bundle = buildFixtureBundle(
        syncGaps: <String, List<SyncSeqGap>>{
          'device-a': <SyncSeqGap>[
            const SyncSeqGap(deviceId: 'device-a', startSeq: 2, endSeq: 4),
          ],
        },
      );
      final Map<String, String> files = const ReportExporter().exportCsvFiles(
        bundle,
      );
      expect(
        files['sync_discrepancies.csv'],
        contains('device_id,start_seq,end_seq,missing_count'),
      );
      expect(files['sync_discrepancies.csv'], contains('device-a,2,4,3'));
    });

    test('CSV 字段包含逗号时使用引号转义', () {
      final ReportBundle bundle = ReportBundle(
        generatedAt: DateTime.utc(2026, 1, 1),
        utcOffsetMinutes: 0,
        eventCount: 0,
        totals: const SalesTotals(
          grossSales: Money.cents(150),
          returnsTotal: Money.zero,
          voidsTotal: Money.zero,
          netSales: Money.cents(150),
          saleCount: 1,
          returnCount: 0,
          voidCount: 0,
          paymentTotals: <String, Money>{'cash,drawer': Money.cents(150)},
        ),
        dailyReports: const <DailySalesReport>[],
        shiftReports: const <ShiftCashReport>[],
        deviceReports: const <DeviceSalesReport>[],
        discrepancies: const <DiscrepancyEntry>[],
      );
      final Map<String, String> files = const ReportExporter().exportCsvFiles(
        bundle,
      );
      expect(files['payments.csv'], contains('overall,all,"cash,drawer",1.50'));
    });

    test('JSON 导出包含全部报表分区与总和', () {
      final ReportBundle bundle = buildFixtureBundle();
      final String encoded = const ReportExporter().encodeJson(bundle);
      final Map<String, Object?> json =
          jsonDecode(encoded) as Map<String, Object?>;

      expect(json['schema'], 'wang_pu_tong.reports.v1');
      expect(json['event_count'], 8);
      expect(json['daily'], isA<List<Object?>>());
      expect((json['daily']! as List<Object?>), hasLength(2));
      expect((json['shifts']! as List<Object?>), hasLength(2));
      expect((json['devices']! as List<Object?>), hasLength(2));
      expect((json['discrepancies']! as List<Object?>), hasLength(1));
      expect(json['sync_discrepancies'], isA<List<Object?>>());
      expect((json['sync_discrepancies']! as List<Object?>), isEmpty);
      expect(json['packaging_sales'], isA<List<Object?>>());
      expect((json['packaging_sales']! as List<Object?>), hasLength(1));
      final Map<String, Object?> packagingTotals =
          json['packaging_sales_totals']! as Map<String, Object?>;
      expect(packagingTotals['sale_leaf_qty'], 3);
      expect(packagingTotals['net_leaf_qty'], 1);
      expect(json['inventory_summary'], isA<List<Object?>>());
      final Map<String, Object?> totals =
          json['totals']! as Map<String, Object?>;
      expect(totals['gross_sales'], 115);
      expect(totals['net_sales'], 80);
    });

    test('JSON 导出包含同步差异清单', () {
      final ReportBundle bundle = buildFixtureBundle(
        syncGaps: <String, List<SyncSeqGap>>{
          'device-a': <SyncSeqGap>[
            const SyncSeqGap(deviceId: 'device-a', startSeq: 2, endSeq: 4),
          ],
        },
      );
      final Map<String, Object?> json =
          jsonDecode(const ReportExporter().encodeJson(bundle))
              as Map<String, Object?>;
      final List<Object?> gaps = json['sync_discrepancies']! as List<Object?>;
      expect(gaps, hasLength(1));
      expect(gaps.single, <String, Object?>{
        'device_id': 'device-a',
        'start_seq': 2,
        'end_seq': 4,
        'missing_count': 3,
      });
    });
  });

  group('ReportExportService', () {
    test('导出 JSON 与 CSV 文件到指定目录', () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'wang_pu_tong_reports_test',
      );
      addTearDown(() async {
        await temp.delete(recursive: true);
      });
      final ReportExportService service = ReportExportService(
        directoryProvider: () async => temp,
      );
      final ReportBundle bundle = buildFixtureBundle();

      final ReportExportResult jsonResult = await service.exportJson(bundle);
      expect(jsonResult.format, 'json');
      expect(jsonResult.files, hasLength(1));
      final File jsonFile = File(jsonResult.files.single);
      expect(await jsonFile.exists(), isTrue);
      final Map<String, Object?> json =
          jsonDecode(await jsonFile.readAsString()) as Map<String, Object?>;
      expect(json['schema'], 'wang_pu_tong.reports.v1');

      final ReportExportResult csvResult = await service.exportCsv(bundle);
      expect(csvResult.format, 'csv');
      expect(csvResult.files, hasLength(10));
      for (final String path in csvResult.files) {
        final File file = File(path);
        expect(await file.exists(), isTrue);
        expect(await file.readAsString(), isNotEmpty);
      }
    });
  });
}
