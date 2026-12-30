import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/reports/domain/report_builder.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';

import 'report_test_fixtures.dart';

void main() {
  group('LedgerReportBuilder', () {
    test('日结、班结、设备与支付方式数字与事件投影一致', () {
      final List<LedgerEvent> events = buildFixtureEvents();
      final LedgerProjection projection = LedgerProjection.rebuild(events);
      final ReportBundle bundle = const LedgerReportBuilder().build(
        projection: projection,
        events: events,
        generatedAt: DateTime.utc(2026, 12, 13, 12),
      );

      expect(bundle.eventCount, 8);
      expect(bundle.totals.grossSales, Money.fromYuan(115));
      expect(bundle.totals.returnsTotal, Money.fromYuan(10));
      expect(bundle.totals.voidsTotal, Money.fromYuan(25));
      expect(bundle.totals.netSales, Money.fromYuan(80));
      expect(bundle.totals.saleCount, 3);
      expect(bundle.totals.returnCount, 1);
      expect(bundle.totals.voidCount, 1);
      expect(bundle.totals.paymentTotals, <String, Money>{
        'cash': Money.fromYuan(20),
        'wechat': Money.fromYuan(20),
        'card': Money.fromYuan(40),
      });

      expect(bundle.dailyReports, hasLength(2));
      final DailySalesReport firstDay = bundle.dailyReports.first;
      expect(firstDay.date, '2026-12-12');
      expect(firstDay.totals.grossSales, Money.fromYuan(75));
      expect(firstDay.totals.returnsTotal, Money.fromYuan(10));
      expect(firstDay.totals.voidsTotal, Money.fromYuan(25));
      expect(firstDay.totals.netSales, Money.fromYuan(40));
      expect(firstDay.totals.saleCount, 2);
      expect(firstDay.totals.returnCount, 1);
      expect(firstDay.totals.voidCount, 1);
      expect(firstDay.totals.paymentTotals, <String, Money>{
        'cash': Money.fromYuan(20),
        'wechat': Money.fromYuan(20),
      });
      final DailySalesReport secondDay = bundle.dailyReports.last;
      expect(secondDay.date, '2026-12-13');
      expect(secondDay.totals.grossSales, Money.fromYuan(40));
      expect(secondDay.totals.paymentTotals, <String, Money>{
        'card': Money.fromYuan(40),
      });

      expect(bundle.shiftReports, hasLength(2));
      final ShiftCashReport shift1 = bundle.shiftReports.first;
      expect(shift1.shiftId, 'shift-1');
      expect(shift1.closed, isTrue);
      expect(shift1.openingCash, Money.fromYuan(100));
      expect(shift1.expectedCash, Money.fromYuan(120));
      expect(shift1.closingCash, Money.fromYuan(115));
      expect(shift1.variance, Money.fromYuan(-5));
      expect(shift1.reportedExpectedCash, Money.fromYuan(120));
      expect(shift1.reportedVariance, Money.fromYuan(-5));
      expect(shift1.hasCashDifference, isTrue);
      expect(shift1.totals.grossSales, Money.fromYuan(75));
      expect(shift1.totals.returnsTotal, Money.fromYuan(10));
      expect(shift1.totals.voidsTotal, Money.fromYuan(25));
      expect(shift1.totals.netSales, Money.fromYuan(40));
      final ShiftCashReport shift2 = bundle.shiftReports.last;
      expect(shift2.shiftId, 'shift-2');
      expect(shift2.closed, isFalse);
      expect(shift2.expectedCash, Money.fromYuan(50));
      expect(shift2.closingCash, isNull);
      expect(shift2.variance, isNull);
      expect(shift2.hasCashDifference, isFalse);

      expect(bundle.deviceReports, hasLength(2));
      final DeviceSalesReport deviceA = bundle.deviceReports.first;
      expect(deviceA.deviceId, 'device-a');
      expect(deviceA.totals.grossSales, Money.fromYuan(75));
      expect(deviceA.totals.returnsTotal, Money.fromYuan(0));
      expect(deviceA.totals.voidsTotal, Money.fromYuan(25));
      expect(deviceA.totals.netSales, Money.fromYuan(50));
      expect(deviceA.totals.saleCount, 2);
      expect(deviceA.totals.voidCount, 1);
      expect(deviceA.totals.paymentTotals, <String, Money>{
        'cash': Money.fromYuan(30),
        'wechat': Money.fromYuan(20),
      });
      final DeviceSalesReport deviceB = bundle.deviceReports.last;
      expect(deviceB.deviceId, 'device-b');
      expect(deviceB.totals.grossSales, Money.fromYuan(40));
      expect(deviceB.totals.returnsTotal, Money.fromYuan(10));
      expect(deviceB.totals.netSales, Money.fromYuan(30));
      expect(deviceB.totals.saleCount, 1);
      expect(deviceB.totals.returnCount, 1);
      expect(deviceB.totals.paymentTotals, <String, Money>{
        'cash': Money.fromYuan(-10),
        'card': Money.fromYuan(40),
      });

      Money sumOf(Iterable<Money> values) => values.fold<Money>(
        Money.zero,
        (Money sum, Money value) => sum + value,
      );
      expect(
        sumOf(
          bundle.deviceReports.map(
            (DeviceSalesReport r) => r.totals.grossSales,
          ),
        ),
        bundle.totals.grossSales,
      );
      expect(
        sumOf(
          bundle.deviceReports.map(
            (DeviceSalesReport r) => r.totals.returnsTotal,
          ),
        ),
        bundle.totals.returnsTotal,
      );
      expect(
        sumOf(
          bundle.deviceReports.map(
            (DeviceSalesReport r) => r.totals.voidsTotal,
          ),
        ),
        bundle.totals.voidsTotal,
      );
      expect(
        sumOf(
          bundle.deviceReports.map((DeviceSalesReport r) => r.totals.netSales),
        ),
        bundle.totals.netSales,
      );

      expect(bundle.discrepancies, hasLength(1));
      expect(bundle.discrepancies.single.code, 'shift_cash_variance');
      expect(bundle.discrepancies.single.referenceId, 'shift-1');
      expect(bundle.discrepancies.single.delta, Money.fromYuan(-5));
    });

    test('差异清单覆盖班结差异、申报不一致、孤儿引用与支付不平', () {
      final Map<String, int> sequences = <String, int>{};
      int nextSeq(String deviceId) {
        sequences[deviceId] = (sequences[deviceId] ?? 0) + 1;
        return sequences[deviceId]!;
      }

      LedgerEvent event({
        required DateTime at,
        required String type,
        required Map<String, Object?> payload,
      }) {
        return LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: nextSeq('device-a'),
          type: type,
          payload: payload,
          now: at,
        );
      }

      final List<LedgerEvent> events = <LedgerEvent>[
        event(
          at: DateTime.utc(2026, 12, 14, 8),
          type: 'shift.opened',
          payload: <String, Object?>{
            'shift_id': 'shift-x',
            'operator_id': 'alice',
            'opening_cash': 0,
          },
        ),
        event(
          at: DateTime.utc(2026, 12, 14, 9),
          type: 'sale.committed',
          payload: <String, Object?>{
            'sale_id': 'sale-x',
            'lines': <Object?>[
              <String, Object?>{
                'stock_unit_id': 'stock-unit-1',
                'sku': 'SKU-1',
                'name': '测试商品',
                'qty': 1,
                'unit_price': 10,
                'discount': 0,
              },
            ],
            'payments': <Object?>[
              <String, Object?>{'method': 'cash', 'amount': 9},
            ],
            'total': 10,
            'operator_id': 'alice',
            'shift_id': 'shift-x',
          },
        ),
        event(
          at: DateTime.utc(2026, 12, 14, 10),
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'missing-sale',
            'reason': '测试',
            'operator_id': 'alice',
          },
        ),
        event(
          at: DateTime.utc(2026, 12, 14, 11),
          type: 'return.committed',
          payload: <String, Object?>{
            'return_id': 'return-x',
            'original_sale_id': 'missing-sale',
            'lines': <Object?>[
              <String, Object?>{
                'stock_unit_id': 'stock-unit-1',
                'sku': 'SKU-1',
                'name': '测试商品',
                'qty': 1,
                'unit_price': 5,
                'discount': 0,
              },
            ],
            'refund_method': 'cash',
            'operator_id': 'alice',
          },
        ),
        event(
          at: DateTime.utc(2026, 12, 14, 12),
          type: 'shift.closed',
          payload: <String, Object?>{
            'shift_id': 'shift-x',
            'closing_cash': 5,
            'expected_cash': 10,
            'variance': 0,
          },
        ),
      ];

      final LedgerProjection projection = LedgerProjection.rebuild(events);
      final ReportBundle bundle = const LedgerReportBuilder().build(
        projection: projection,
        events: events,
        generatedAt: DateTime.utc(2026, 12, 14, 12),
      );

      final Set<String> codes = bundle.discrepancies
          .map((DiscrepancyEntry entry) => entry.code)
          .toSet();
      expect(
        codes,
        containsAll(<String>[
          'sale_payment_mismatch',
          'orphan_void',
          'orphan_return',
          'shift_cash_variance',
          'shift_variance_mismatch',
          'shift_expected_cash_mismatch',
        ]),
      );
      final DiscrepancyEntry cashVariance = bundle.discrepancies.firstWhere(
        (DiscrepancyEntry entry) => entry.code == 'shift_cash_variance',
      );
      expect(cashVariance.expected, Money.fromYuan(9));
      expect(cashVariance.actual, Money.fromYuan(5));
      expect(cashVariance.delta, Money.fromYuan(-4));
    });

    test('同步差异清单按设备整理账本 seq 缺口', () {
      final List<LedgerEvent> events = buildFixtureEvents();
      final LedgerProjection projection = LedgerProjection.rebuild(events);
      final ReportBundle bundle = const LedgerReportBuilder().build(
        projection: projection,
        events: events,
        syncGaps: <String, List<SyncSeqGap>>{
          'device-b': <SyncSeqGap>[
            const SyncSeqGap(deviceId: 'device-b', startSeq: 4, endSeq: 6),
          ],
          'device-a': <SyncSeqGap>[
            const SyncSeqGap(deviceId: 'device-a', startSeq: 2, endSeq: 3),
          ],
        },
        generatedAt: DateTime.utc(2026, 12, 13, 12),
      );

      expect(bundle.syncDiscrepancies, hasLength(2));
      expect(bundle.syncDiscrepancies.first.deviceId, 'device-a');
      expect(bundle.syncDiscrepancies.first.startSeq, 2);
      expect(bundle.syncDiscrepancies.first.endSeq, 3);
      expect(bundle.syncDiscrepancies.first.missingCount, 2);
      expect(bundle.syncDiscrepancies.last.deviceId, 'device-b');
      expect(bundle.syncDiscrepancies.last.toJson(), <String, Object?>{
        'device_id': 'device-b',
        'start_seq': 4,
        'end_seq': 6,
        'missing_count': 3,
      });
      final List<DiscrepancyEntry> gapEntries = bundle.discrepancies
          .where((DiscrepancyEntry entry) => entry.code == 'sync_seq_gap')
          .toList();
      expect(gapEntries, hasLength(2));
      expect(gapEntries.first.referenceId, 'device-a:2-3');
      expect(gapEntries.first.message, contains('缺失 2 条'));
      expect(gapEntries.first.severity, DiscrepancySeverity.warning);
    });
  });
}
