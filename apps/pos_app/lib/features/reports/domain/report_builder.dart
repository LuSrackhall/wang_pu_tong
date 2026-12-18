import 'package:ledger_core/ledger_core.dart';

import 'report_models.dart';

/// 从事件账本投影构建日结、班结、设备、支付方式与差异清单报表。
///
/// 所有金额都来自 [LedgerProjection]，保证报表数字与事件投影一致；设备
/// 维度通过事件的 `device_id` 归属还原，各维度合计与总投影相同。
class LedgerReportBuilder {
  const LedgerReportBuilder({this.utcOffsetMinutes = 0});

  /// 把 UTC 事件时间转换为门店本地日期的时区偏移（分钟）。
  final int utcOffsetMinutes;

  ReportBundle build({
    required LedgerProjection projection,
    required Iterable<LedgerEvent> events,
    Map<String, List<SyncSeqGap>> syncGaps = const <String, List<SyncSeqGap>>{},
    DateTime? generatedAt,
  }) {
    final List<LedgerEvent> eventList = events.toList(growable: false);
    final Map<String, String> deviceByEventId = <String, String>{
      for (final LedgerEvent event in eventList) event.eventId: event.deviceId,
    };
    return ReportBundle(
      generatedAt: (generatedAt ?? DateTime.now()).toUtc(),
      utcOffsetMinutes: utcOffsetMinutes,
      eventCount: eventList.length,
      totals: SalesTotals.fromSummary(projection.sales.summary),
      dailyReports: _dailyReports(projection),
      shiftReports: _shiftReports(projection),
      deviceReports: _deviceReports(projection, deviceByEventId),
      discrepancies: _discrepancies(projection, syncGaps),
      syncDiscrepancies: _syncDiscrepancies(syncGaps),
    );
  }

  List<SyncDiscrepancyEntry> _syncDiscrepancies(
    Map<String, List<SyncSeqGap>> syncGaps,
  ) {
    final List<String> deviceIds = syncGaps.keys.toList()..sort();
    final List<SyncDiscrepancyEntry> entries = <SyncDiscrepancyEntry>[];
    for (final String deviceId in deviceIds) {
      for (final SyncSeqGap gap in syncGaps[deviceId]!) {
        entries.add(
          SyncDiscrepancyEntry(
            deviceId: deviceId,
            startSeq: gap.startSeq,
            endSeq: gap.endSeq,
          ),
        );
      }
    }
    entries.sort((SyncDiscrepancyEntry a, SyncDiscrepancyEntry b) {
      final int byDevice = a.deviceId.compareTo(b.deviceId);
      if (byDevice != 0) {
        return byDevice;
      }
      final int byStart = a.startSeq.compareTo(b.startSeq);
      return byStart != 0 ? byStart : a.endSeq.compareTo(b.endSeq);
    });
    return List<SyncDiscrepancyEntry>.unmodifiable(entries);
  }

  List<DailySalesReport> _dailyReports(LedgerProjection projection) {
    final Map<String, SalesSummary> summaries = projection.dailySummaries(
      utcOffsetMinutes: utcOffsetMinutes,
    );
    final List<String> dates = summaries.keys.toList()..sort();
    return List<DailySalesReport>.unmodifiable(<DailySalesReport>[
      for (final String date in dates)
        DailySalesReport(
          date: date,
          totals: SalesTotals.fromSummary(summaries[date]!),
        ),
    ]);
  }

  List<ShiftCashReport> _shiftReports(LedgerProjection projection) {
    final List<ShiftRecord> shifts = _sortedShifts(projection);
    return List<ShiftCashReport>.unmodifiable(<ShiftCashReport>[
      for (final ShiftRecord shift in shifts) _shiftReport(projection, shift),
    ]);
  }

  ShiftCashReport _shiftReport(LedgerProjection projection, ShiftRecord shift) {
    final ShiftReport? report = projection.shiftReport(shift.shiftId);
    final SalesSummary summary = report?.sales ?? SalesSummary.empty;
    final num expectedCash = report?.expectedCash ?? shift.openingCash;
    final num? closingCash = shift.closingCash;
    return ShiftCashReport(
      shiftId: shift.shiftId,
      operatorId: shift.operatorId,
      openedAt: shift.openedAt,
      closedAt: shift.closedAt,
      closed: shift.closed,
      openingCash: shift.openingCash,
      totals: SalesTotals.fromSummary(summary),
      expectedCash: expectedCash,
      closingCash: closingCash,
      variance: closingCash == null ? null : closingCash - expectedCash,
      reportedExpectedCash: shift.reportedExpectedCash,
      reportedVariance: shift.reportedVariance,
    );
  }

  List<DeviceSalesReport> _deviceReports(
    LedgerProjection projection,
    Map<String, String> deviceByEventId,
  ) {
    final Map<String, _DeviceAccumulator> accumulators =
        <String, _DeviceAccumulator>{};
    _DeviceAccumulator accumulatorFor(String? deviceId) {
      return accumulators.putIfAbsent(
        deviceId ?? 'unknown',
        _DeviceAccumulator.new,
      );
    }

    for (final SaleRecord sale in projection.sales.sales.values) {
      final _DeviceAccumulator accumulator = accumulatorFor(
        deviceByEventId[sale.eventId],
      );
      accumulator.grossSales += sale.total;
      accumulator.saleCount += 1;
      for (final PaymentRecord payment in sale.payments) {
        accumulator.addPayment(payment.method, payment.amount);
      }
      if (sale.voided) {
        accumulator.voidsTotal += sale.total;
        accumulator.voidCount += 1;
        for (final PaymentRecord payment in sale.payments) {
          accumulator.addPayment(payment.method, -payment.amount);
        }
      }
    }
    for (final ReturnRecord record in projection.sales.returns.values) {
      final _DeviceAccumulator accumulator = accumulatorFor(
        deviceByEventId[record.eventId],
      );
      accumulator.returnsTotal += record.total;
      accumulator.returnCount += 1;
      accumulator.addPayment(record.refundMethod, -record.total);
    }

    final List<String> deviceIds = accumulators.keys.toList()..sort();
    return List<DeviceSalesReport>.unmodifiable(<DeviceSalesReport>[
      for (final String deviceId in deviceIds)
        DeviceSalesReport(
          deviceId: deviceId,
          totals: accumulators[deviceId]!.toTotals(),
        ),
    ]);
  }

  List<DiscrepancyEntry> _discrepancies(
    LedgerProjection projection,
    Map<String, List<SyncSeqGap>> syncGaps,
  ) {
    final List<DiscrepancyEntry> entries = <DiscrepancyEntry>[];
    final Set<String> unassignedShiftIds = <String>{};
    for (final SaleRecord sale in projection.sales.sales.values) {
      if (!projection.shifts.shifts.containsKey(sale.shiftId) &&
          unassignedShiftIds.add(sale.shiftId)) {
        entries.add(
          DiscrepancyEntry(
            code: 'unassigned_shift',
            severity: DiscrepancySeverity.warning,
            referenceId: sale.shiftId,
            message:
                '存在不属于任何班次的收银流水（shift_id=${sale.shiftId}），'
                '未计入班次现金汇总',
          ),
        );
      }
    }
    for (final ShiftRecord shift in _sortedShifts(projection)) {
      if (!shift.closed) {
        continue;
      }
      final ShiftReport? report = projection.shiftReport(shift.shiftId);
      if (report == null) {
        continue;
      }
      final num expected = report.expectedCash;
      final num? closing = shift.closingCash;
      if (closing != null) {
        final num variance = closing - expected;
        if (variance.abs() >= moneyEpsilon) {
          entries.add(
            DiscrepancyEntry(
              code: 'shift_cash_variance',
              severity: DiscrepancySeverity.warning,
              referenceId: shift.shiftId,
              message:
                  '班结现金差异：实收 ${_amount(closing)}，'
                  '应有 ${_amount(expected)}',
              expected: expected,
              actual: closing,
              delta: variance,
            ),
          );
        }
        final num? reportedVariance = shift.reportedVariance;
        if (reportedVariance != null &&
            (reportedVariance - variance).abs() >= moneyEpsilon) {
          entries.add(
            DiscrepancyEntry(
              code: 'shift_variance_mismatch',
              severity: DiscrepancySeverity.error,
              referenceId: shift.shiftId,
              message:
                  '班结申报差异与投影计算不一致：申报 '
                  '${_amount(reportedVariance)}，计算 ${_amount(variance)}',
              expected: variance,
              actual: reportedVariance,
              delta: reportedVariance - variance,
            ),
          );
        }
      }
      final num? reportedExpected = shift.reportedExpectedCash;
      if (reportedExpected != null &&
          (reportedExpected - expected).abs() >= moneyEpsilon) {
        entries.add(
          DiscrepancyEntry(
            code: 'shift_expected_cash_mismatch',
            severity: DiscrepancySeverity.error,
            referenceId: shift.shiftId,
            message:
                '班结申报应有现金与投影计算不一致：申报 '
                '${_amount(reportedExpected)}，计算 ${_amount(expected)}',
            expected: expected,
            actual: reportedExpected,
            delta: reportedExpected - expected,
          ),
        );
      }
    }
    for (final ReturnRecord record in projection.sales.returns.values) {
      if (projection.sales.sale(record.originalSaleId) == null) {
        entries.add(
          DiscrepancyEntry(
            code: 'orphan_return',
            severity: DiscrepancySeverity.error,
            referenceId: record.returnId,
            message: '退货单引用了不存在的原收银单 ${record.originalSaleId}',
          ),
        );
      }
    }
    for (final SaleVoidRecord record in projection.sales.voids.values) {
      if (projection.sales.sale(record.saleId) == null) {
        entries.add(
          DiscrepancyEntry(
            code: 'orphan_void',
            severity: DiscrepancySeverity.error,
            referenceId: record.saleId,
            message: '冲正事件引用了不存在的收银单 ${record.saleId}',
          ),
        );
      }
    }
    for (final SaleRecord sale in projection.sales.sales.values) {
      final num paymentTotal = sale.payments.fold<num>(
        0,
        (num sum, PaymentRecord payment) => sum + payment.amount,
      );
      if ((paymentTotal - sale.total).abs() >= moneyEpsilon) {
        entries.add(
          DiscrepancyEntry(
            code: 'sale_payment_mismatch',
            severity: DiscrepancySeverity.error,
            referenceId: sale.saleId,
            message:
                '收银单支付合计与单据金额不一致：支付 '
                '${_amount(paymentTotal)}，单据 ${_amount(sale.total)}',
            expected: sale.total,
            actual: paymentTotal,
            delta: paymentTotal - sale.total,
          ),
        );
      }
    }
    for (final String deviceId in syncGaps.keys.toList()..sort()) {
      for (final SyncSeqGap gap in syncGaps[deviceId]!) {
        entries.add(
          DiscrepancyEntry(
            code: 'sync_seq_gap',
            severity: DiscrepancySeverity.warning,
            referenceId: '$deviceId:${gap.startSeq}-${gap.endSeq}',
            message:
                '设备 $deviceId 存在事件序号缺口：'
                'seq ${gap.startSeq}–${gap.endSeq}（缺失 ${gap.length} 条）',
          ),
        );
      }
    }
    entries.sort((DiscrepancyEntry a, DiscrepancyEntry b) {
      final int bySeverity = b.severity.index.compareTo(a.severity.index);
      if (bySeverity != 0) {
        return bySeverity;
      }
      final int byCode = a.code.compareTo(b.code);
      return byCode != 0 ? byCode : a.referenceId.compareTo(b.referenceId);
    });
    return List<DiscrepancyEntry>.unmodifiable(entries);
  }

  List<ShiftRecord> _sortedShifts(LedgerProjection projection) {
    final List<ShiftRecord> shifts =
        projection.shifts.shifts.values.toList(growable: false)..sort((
          ShiftRecord a,
          ShiftRecord b,
        ) {
          final int byOpenedAt = a.openedAt.compareTo(b.openedAt);
          return byOpenedAt != 0 ? byOpenedAt : a.shiftId.compareTo(b.shiftId);
        });
    return shifts;
  }

  static String _amount(num value) => value.toStringAsFixed(2);
}

class _DeviceAccumulator {
  num grossSales = 0;
  num returnsTotal = 0;
  num voidsTotal = 0;
  int saleCount = 0;
  int returnCount = 0;
  int voidCount = 0;
  final Map<String, num> paymentTotals = <String, num>{};

  void addPayment(String method, num amount) {
    paymentTotals[method] = (paymentTotals[method] ?? 0) + amount;
  }

  SalesTotals toTotals() => SalesTotals(
    grossSales: grossSales,
    returnsTotal: returnsTotal,
    voidsTotal: voidsTotal,
    netSales: grossSales - returnsTotal - voidsTotal,
    saleCount: saleCount,
    returnCount: returnCount,
    voidCount: voidCount,
    paymentTotals: Map<String, num>.unmodifiable(paymentTotals),
  );
}
