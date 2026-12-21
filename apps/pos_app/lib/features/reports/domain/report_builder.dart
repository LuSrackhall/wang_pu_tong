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
    final List<PackagingSalesRow> packagingRows = _packagingSales(projection);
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
      packagingSales: packagingRows,
      packagingSalesTotals: _packagingSalesTotals(packagingRows),
      inventorySummary: _inventorySummary(projection),
    );
  }

  /// 按包装形态销售明细：只按行快照分组，不查当前形态表、不改写历史。
  ///
  /// 旧事件没有形态快照时回退到旧单形态：`legacy:form:<productId>`、
  /// 形态名取旧 unit（空为「件」）、路径 `[形态名]`、`leaf_qty = qty`。
  List<PackagingSalesRow> _packagingSales(LedgerProjection projection) {
    final Map<String, _PackagingSalesAccumulator> accumulators =
        <String, _PackagingSalesAccumulator>{};

    _PackagingSalesAccumulator accumulatorFor(
      String productId,
      SaleLine line,
    ) {
      final ProductRecord? product = projection.products.product(productId);
      final String productName = (product?.name ?? line.name).trim();
      final String formId =
          line.formId ?? ProductProjection.legacyFormIdFor(productId);
      final String legacyName = (product?.unit.trim() ?? '').isEmpty
          ? '件'
          : product!.unit.trim();
      final String formName = line.formNameSnapshot ?? legacyName;
      final List<String> formPath = line.formPathSnapshot ??
          <String>[formName];
      final String key =
          '$productId\u0000$formId\u0000$formName\u0000${formPath.join('/')}';
      return accumulators.putIfAbsent(
        key,
        () => _PackagingSalesAccumulator(
          productId: productId,
          productName: productName,
          formId: formId,
          formName: formName,
          formPath: List<String>.unmodifiable(formPath),
        ),
      );
    }

    for (final SaleRecord sale in projection.sales.sales.values) {
      for (final SaleLine line in sale.lines) {
        final _PackagingSalesAccumulator accumulator = accumulatorFor(
          line.productId,
          line,
        );
        final num leafQty = _lineLeafQty(line);
        accumulator.saleQty += line.qty;
        accumulator.saleLeafQty += leafQty;
        accumulator.saleAmount += line.total;
        if (sale.voided) {
          accumulator.voidQty += line.qty;
          accumulator.voidLeafQty += leafQty;
          accumulator.voidAmount += line.total;
        }
      }
    }
    for (final ReturnRecord record in projection.sales.returns.values) {
      for (final SaleLine line in record.lines) {
        final _PackagingSalesAccumulator accumulator = accumulatorFor(
          line.productId,
          line,
        );
        final num leafQty = _lineLeafQty(line);
        accumulator.returnQty += line.qty;
        accumulator.returnLeafQty += leafQty;
        accumulator.returnAmount += line.total;
      }
    }

    final List<PackagingSalesRow> rows = <PackagingSalesRow>[
      for (final _PackagingSalesAccumulator accumulator
          in accumulators.values)
        accumulator.toRow(),
    ];
    rows.sort((PackagingSalesRow a, PackagingSalesRow b) {
      final int byProduct = a.productName.compareTo(b.productName);
      if (byProduct != 0) {
        return byProduct;
      }
      final int byProductId = a.productId.compareTo(b.productId);
      if (byProductId != 0) {
        return byProductId;
      }
      final int byPath = a.formPathText.compareTo(b.formPathText);
      if (byPath != 0) {
        return byPath;
      }
      final int byForm = a.formName.compareTo(b.formName);
      return byForm != 0 ? byForm : a.formId.compareTo(b.formId);
    });
    return List<PackagingSalesRow>.unmodifiable(rows);
  }

  static num _lineLeafQty(SaleLine line) {
    final num? snapshotLeafQty = line.leafQty;
    if (snapshotLeafQty != null) {
      return snapshotLeafQty;
    }
    final int? factor = line.leafQtySnapshot;
    return factor == null ? line.qty : line.qty * factor;
  }

  static PackagingSalesTotals _packagingSalesTotals(
    List<PackagingSalesRow> rows,
  ) {
    num saleLeafQty = 0;
    Money saleAmount = Money.zero;
    num returnLeafQty = 0;
    Money returnAmount = Money.zero;
    num voidLeafQty = 0;
    Money voidAmount = Money.zero;
    for (final PackagingSalesRow row in rows) {
      saleLeafQty += row.saleLeafQty;
      saleAmount += row.saleAmount;
      returnLeafQty += row.returnLeafQty;
      returnAmount += row.returnAmount;
      voidLeafQty += row.voidLeafQty;
      voidAmount += row.voidAmount;
    }
    return PackagingSalesTotals(
      saleLeafQty: saleLeafQty,
      saleAmount: saleAmount,
      returnLeafQty: returnLeafQty,
      returnAmount: returnAmount,
      voidLeafQty: voidLeafQty,
      voidAmount: voidAmount,
    );
  }

  List<PackagingInventoryRow> _inventorySummary(LedgerProjection projection) {
    final Set<String> productIds = <String>{
      ...projection.products.products.keys,
      ...projection.inventory.stockLevels.keys,
    };
    final List<PackagingInventoryRow> rows = <PackagingInventoryRow>[];
    for (final String productId in productIds) {
      final ProductRecord? product = projection.products.product(productId);
      final num leafQty = projection.inventory.stockFor(productId);
      final List<PackagingFormRecord> forms = projection.products
          .formsForProduct(productId);
      String leafFormName = '';
      for (final PackagingFormRecord form in forms) {
        if (projection.products.leafQtyOf(form.formId) == 1) {
          leafFormName = form.name;
          break;
        }
      }
      if (leafFormName.isEmpty) {
        final String unit = product?.unit.trim() ?? '';
        leafFormName = unit.isEmpty ? '件' : unit;
      }
      rows.add(
        PackagingInventoryRow(
          productId: productId,
          productName: (product?.name ?? productId).trim(),
          sku: product?.sku ?? '',
          leafQty: leafQty,
          leafFormName: leafFormName,
          breakdown: leafQty < 0
              ? const <PackagingQtyBreakdown>[]
              : projection.products.breakdownLeafQty(productId, leafQty),
        ),
      );
    }
    rows.sort((PackagingInventoryRow a, PackagingInventoryRow b) {
      final int byName = a.productName.compareTo(b.productName);
      if (byName != 0) {
        return byName;
      }
      final int bySku = a.sku.compareTo(b.sku);
      return bySku != 0 ? bySku : a.productId.compareTo(b.productId);
    });
    return List<PackagingInventoryRow>.unmodifiable(rows);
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
    final Money expectedCash = report?.expectedCash ?? shift.openingCash;
    final Money? closingCash = shift.closingCash;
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
      final Money expected = report.expectedCash;
      final Money? closing = shift.closingCash;
      if (closing != null) {
        final Money variance = closing - expected;
        if (!variance.isZero) {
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
        final Money? reportedVariance = shift.reportedVariance;
        if (reportedVariance != null && reportedVariance != variance) {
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
      final Money? reportedExpected = shift.reportedExpectedCash;
      if (reportedExpected != null && reportedExpected != expected) {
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
      final Money paymentTotal = sale.payments.fold<Money>(
        Money.zero,
        (Money sum, PaymentRecord payment) => sum + payment.amount,
      );
      if (paymentTotal != sale.total) {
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

  static String _amount(Money value) => value.toStringAsFixed(2);
}

class _DeviceAccumulator {
  Money grossSales = Money.zero;
  Money returnsTotal = Money.zero;
  Money voidsTotal = Money.zero;
  int saleCount = 0;
  int returnCount = 0;
  int voidCount = 0;
  final Map<String, Money> paymentTotals = <String, Money>{};

  void addPayment(String method, Money amount) {
    paymentTotals[method] = (paymentTotals[method] ?? Money.zero) + amount;
  }

  SalesTotals toTotals() => SalesTotals(
    grossSales: grossSales,
    returnsTotal: returnsTotal,
    voidsTotal: voidsTotal,
    netSales: grossSales - returnsTotal - voidsTotal,
    saleCount: saleCount,
    returnCount: returnCount,
    voidCount: voidCount,
    paymentTotals: Map<String, Money>.unmodifiable(paymentTotals),
  );
}

class _PackagingSalesAccumulator {
  _PackagingSalesAccumulator({
    required this.productId,
    required this.productName,
    required this.formId,
    required this.formName,
    required this.formPath,
  });

  final String productId;
  final String productName;
  final String formId;
  final String formName;
  final List<String> formPath;

  num saleQty = 0;
  num saleLeafQty = 0;
  Money saleAmount = Money.zero;
  num returnQty = 0;
  num returnLeafQty = 0;
  Money returnAmount = Money.zero;
  num voidQty = 0;
  num voidLeafQty = 0;
  Money voidAmount = Money.zero;

  PackagingSalesRow toRow() => PackagingSalesRow(
    productId: productId,
    productName: productName,
    formId: formId,
    formName: formName,
    formPath: formPath,
    saleQty: saleQty,
    saleLeafQty: saleLeafQty,
    saleAmount: saleAmount,
    returnQty: returnQty,
    returnLeafQty: returnLeafQty,
    returnAmount: returnAmount,
    voidQty: voidQty,
    voidLeafQty: voidLeafQty,
    voidAmount: voidAmount,
  );
}
