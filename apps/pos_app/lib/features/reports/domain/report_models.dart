import 'package:ledger_core/ledger_core.dart';

/// 销售金额与笔数合计，口径与 [SalesSummary] 保持一致。
class SalesTotals {
  const SalesTotals({
    required this.grossSales,
    required this.returnsTotal,
    required this.voidsTotal,
    required this.netSales,
    required this.saleCount,
    required this.returnCount,
    required this.voidCount,
    required this.paymentTotals,
  });

  factory SalesTotals.fromSummary(SalesSummary summary) {
    return SalesTotals(
      grossSales: summary.grossSales,
      returnsTotal: summary.returnsTotal,
      voidsTotal: summary.voidsTotal,
      netSales: summary.netSales,
      saleCount: summary.saleCount,
      returnCount: summary.returnCount,
      voidCount: summary.voidCount,
      paymentTotals: Map<String, Money>.unmodifiable(summary.paymentTotals),
    );
  }

  static const SalesTotals empty = SalesTotals(
    grossSales: Money.zero,
    returnsTotal: Money.zero,
    voidsTotal: Money.zero,
    netSales: Money.zero,
    saleCount: 0,
    returnCount: 0,
    voidCount: 0,
    paymentTotals: <String, Money>{},
  );

  final Money grossSales;
  final Money returnsTotal;
  final Money voidsTotal;
  final Money netSales;
  final int saleCount;
  final int returnCount;
  final int voidCount;

  /// 支付方式 -> 净金额；收银为正，退货与冲正为负。
  final Map<String, Money> paymentTotals;

  Map<String, Object?> toJson() => <String, Object?>{
    'gross_sales': grossSales.toYuan(),
    'returns_total': returnsTotal.toYuan(),
    'voids_total': voidsTotal.toYuan(),
    'net_sales': netSales.toYuan(),
    'sale_count': saleCount,
    'return_count': returnCount,
    'void_count': voidCount,
    'payment_totals': <String, Object?>{
      for (final MapEntry<String, Money> entry in paymentTotals.entries)
        entry.key: entry.value.toYuan(),
    },
  };
}

/// 日结报表：按门店本地自然日汇总。
class DailySalesReport {
  const DailySalesReport({required this.date, required this.totals});

  /// 本地日期，格式 `yyyy-MM-dd`。
  final String date;

  final SalesTotals totals;

  Map<String, Object?> toJson() => <String, Object?>{
    'date': date,
    'totals': totals.toJson(),
  };
}

/// 班结报表：班次信息、销售汇总与现金差异。
class ShiftCashReport {
  const ShiftCashReport({
    required this.shiftId,
    required this.operatorId,
    required this.openedAt,
    required this.closedAt,
    required this.closed,
    required this.openingCash,
    required this.totals,
    required this.expectedCash,
    required this.closingCash,
    required this.variance,
    required this.reportedExpectedCash,
    required this.reportedVariance,
  });

  final String shiftId;
  final String operatorId;
  final DateTime openedAt;
  final DateTime? closedAt;
  final bool closed;

  /// 开班现金。
  final Money openingCash;

  final SalesTotals totals;

  /// 应有现金 = 开班现金 + 本班次现金净额（现金收银 − 现金退货 − 现金冲正）。
  final Money expectedCash;

  /// 关班申报的实收现金；未关班为 null。
  final Money? closingCash;

  /// 现金差异 = 实收现金 − 应有现金；未关班为 null。
  final Money? variance;

  /// 关班事件中申报的应有现金。
  final Money? reportedExpectedCash;

  /// 关班事件中申报的现金差异。
  final Money? reportedVariance;

  bool get hasCashDifference => variance != null && !variance!.isZero;

  Map<String, Object?> toJson() => <String, Object?>{
    'shift_id': shiftId,
    'operator_id': operatorId,
    'opened_at': openedAt.toUtc().toIso8601String(),
    'closed_at': closedAt?.toUtc().toIso8601String(),
    'closed': closed,
    'opening_cash': openingCash.toYuan(),
    'expected_cash': expectedCash.toYuan(),
    'closing_cash': closingCash?.toYuan(),
    'variance': variance?.toYuan(),
    'reported_expected_cash': reportedExpectedCash?.toYuan(),
    'reported_variance': reportedVariance?.toYuan(),
    'has_cash_difference': hasCashDifference,
    'totals': totals.toJson(),
  };
}

/// 设备维度报表：按产生事件的设备汇总销售数据。
class DeviceSalesReport {
  const DeviceSalesReport({required this.deviceId, required this.totals});

  final String deviceId;
  final SalesTotals totals;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'totals': totals.toJson(),
  };
}

/// 差异严重程度。
enum DiscrepancySeverity {
  info('info', '提示'),
  warning('warning', '警告'),
  error('error', '错误');

  const DiscrepancySeverity(this.wireName, this.label);

  final String wireName;
  final String label;
}

/// 差异清单中的一条记录。
class DiscrepancyEntry {
  const DiscrepancyEntry({
    required this.code,
    required this.severity,
    required this.referenceId,
    required this.message,
    this.expected,
    this.actual,
    this.delta,
  });

  final String code;
  final DiscrepancySeverity severity;
  final String referenceId;
  final String message;
  final Money? expected;
  final Money? actual;
  final Money? delta;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'severity': severity.wireName,
    'reference_id': referenceId,
    'message': message,
    'expected': expected?.toYuan(),
    'actual': actual?.toYuan(),
    'delta': delta?.toYuan(),
  };
}

/// 同步差异清单条目：本端账本中某台设备缺失的一段事件序号区间（闭区间）。
class SyncDiscrepancyEntry {
  const SyncDiscrepancyEntry({
    required this.deviceId,
    required this.startSeq,
    required this.endSeq,
  });

  final String deviceId;
  final int startSeq;
  final int endSeq;

  /// 该缺口区间内缺失的事件条数。
  int get missingCount => endSeq - startSeq + 1;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'start_seq': startSeq,
    'end_seq': endSeq,
    'missing_count': missingCount,
  };
}

/// 按包装形态销售明细的一行：按销售/退货行快照分组，不用当前形态表回查。
///
/// 同一行里的 `qty` 是该形态的件数；跨形态数量汇总只能累加 `leaf_qty`。
class PackagingSalesRow {
  const PackagingSalesRow({
    required this.productId,
    required this.productName,
    required this.formId,
    required this.formName,
    required this.formPath,
    required this.saleQty,
    required this.saleLeafQty,
    required this.saleAmount,
    required this.returnQty,
    required this.returnLeafQty,
    required this.returnAmount,
    required this.voidQty,
    required this.voidLeafQty,
    required this.voidAmount,
  });

  final String productId;
  final String productName;

  /// 快照中的形态 ID；旧事件无快照时为 `legacy:form:<productId>`。
  final String formId;

  /// 快照中的形态名；旧事件无快照时回退为旧单形态名（unit 或 件）。
  final String formName;

  /// 快照中的根→形态路径（如 [条, 盒, 支]）。
  final List<String> formPath;

  final num saleQty;
  final num saleLeafQty;
  final Money saleAmount;
  final num returnQty;
  final num returnLeafQty;
  final Money returnAmount;
  final num voidQty;
  final num voidLeafQty;
  final Money voidAmount;

  num get netQty => saleQty - returnQty - voidQty;

  /// 净叶件数 = 销售 leaf_qty − 退货 leaf_qty − 冲正 leaf_qty。
  num get netLeafQty => saleLeafQty - returnLeafQty - voidLeafQty;

  Money get netAmount => saleAmount - returnAmount - voidAmount;

  /// 形态路径展示文本（根→形态，`/` 分隔）。
  String get formPathText => formPath.join('/');

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    'product_name': productName,
    'form_id': formId,
    'form_name': formName,
    'form_path': formPath,
    'sale_qty': saleQty,
    'sale_leaf_qty': saleLeafQty,
    'sale_amount': saleAmount.toYuan(),
    'return_qty': returnQty,
    'return_leaf_qty': returnLeafQty,
    'return_amount': returnAmount.toYuan(),
    'void_qty': voidQty,
    'void_leaf_qty': voidLeafQty,
    'void_amount': voidAmount.toYuan(),
    'net_qty': netQty,
    'net_leaf_qty': netLeafQty,
    'net_amount': netAmount.toYuan(),
  };
}

/// 按包装形态明细的数量/金额汇总：数量只汇总 `leaf_qty`，不汇总 `qty`。
class PackagingSalesTotals {
  const PackagingSalesTotals({
    required this.saleLeafQty,
    required this.saleAmount,
    required this.returnLeafQty,
    required this.returnAmount,
    required this.voidLeafQty,
    required this.voidAmount,
  });

  static const PackagingSalesTotals empty = PackagingSalesTotals(
    saleLeafQty: 0,
    saleAmount: Money.zero,
    returnLeafQty: 0,
    returnAmount: Money.zero,
    voidLeafQty: 0,
    voidAmount: Money.zero,
  );

  final num saleLeafQty;
  final Money saleAmount;
  final num returnLeafQty;
  final Money returnAmount;
  final num voidLeafQty;
  final Money voidAmount;

  num get netLeafQty => saleLeafQty - returnLeafQty - voidLeafQty;

  Money get netAmount => saleAmount - returnAmount - voidAmount;

  Map<String, Object?> toJson() => <String, Object?>{
    'sale_leaf_qty': saleLeafQty,
    'sale_amount': saleAmount.toYuan(),
    'return_leaf_qty': returnLeafQty,
    'return_amount': returnAmount.toYuan(),
    'void_leaf_qty': voidLeafQty,
    'void_amount': voidAmount.toYuan(),
    'net_leaf_qty': netLeafQty,
    'net_amount': netAmount.toYuan(),
  };
}

/// 库存汇总的一行：商品共享库存池当前叶件数与混合展示。
class PackagingInventoryRow {
  const PackagingInventoryRow({
    required this.productId,
    required this.productName,
    required this.sku,
    required this.leafQty,
    required this.leafFormName,
    required this.breakdown,
  });

  final String productId;
  final String productName;
  final String sku;

  /// 当前库存（叶件数，可为负）。
  final num leafQty;

  /// 叶形态名（旧单形态为旧 unit 或 件）。
  final String leafFormName;

  /// 按包装树自顶向下取整的混合展示。
  final List<PackagingQtyBreakdown> breakdown;

  bool get isNegative => leafQty < 0;

  /// 混合展示文本，如「8 条 8 盒 19 支」；负库存直接显示叶件数，如「-1 瓶」。
  String get breakdownText {
    if (isNegative) {
      final String qty = leafQty == leafQty.roundToDouble()
          ? leafQty.round().toString()
          : leafQty.toString();
      return '$qty $leafFormName';
    }
    final List<String> parts = <String>[
      for (final PackagingQtyBreakdown part in breakdown)
        if (part.qty > 0) '${part.qty} ${part.name}',
    ];
    if (parts.isEmpty) {
      return '0 $leafFormName';
    }
    return parts.join(' ');
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    'product_name': productName,
    'sku': sku,
    'leaf_qty': leafQty,
    'leaf_form_name': leafFormName,
    'breakdown_text': breakdownText,
    'is_negative': isNegative,
    'breakdown': <Object?>[
      for (final PackagingQtyBreakdown part in breakdown)
        <String, Object?>{
          'form_id': part.formId,
          'form_name': part.name,
          'qty': part.qty,
        },
    ],
  };
}

/// 一次报表构建的完整结果。
class ReportBundle {
  const ReportBundle({
    required this.generatedAt,
    required this.utcOffsetMinutes,
    required this.eventCount,
    required this.totals,
    required this.dailyReports,
    required this.shiftReports,
    required this.deviceReports,
    required this.discrepancies,
    this.syncDiscrepancies = const <SyncDiscrepancyEntry>[],
    this.packagingSales = const <PackagingSalesRow>[],
    this.packagingSalesTotals = PackagingSalesTotals.empty,
    this.inventorySummary = const <PackagingInventoryRow>[],
  });

  final DateTime generatedAt;
  final int utcOffsetMinutes;
  final int eventCount;
  final SalesTotals totals;
  final List<DailySalesReport> dailyReports;
  final List<ShiftCashReport> shiftReports;
  final List<DeviceSalesReport> deviceReports;
  final List<DiscrepancyEntry> discrepancies;

  /// 同步差异清单：事件账本中按设备记录的 seq 缺口。
  final List<SyncDiscrepancyEntry> syncDiscrepancies;

  /// 按包装形态销售明细：按快照字段分组。
  final List<PackagingSalesRow> packagingSales;

  /// 按包装形态数量/金额汇总：数量汇总用 leaf_qty。
  final PackagingSalesTotals packagingSalesTotals;

  /// 库存汇总：商品共享库存池当前叶件数与混合展示。
  final List<PackagingInventoryRow> inventorySummary;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': 'wang_pu_tong.reports.v1',
    'generated_at': generatedAt.toUtc().toIso8601String(),
    'utc_offset_minutes': utcOffsetMinutes,
    'event_count': eventCount,
    'totals': totals.toJson(),
    'daily': <Object?>[
      for (final DailySalesReport report in dailyReports) report.toJson(),
    ],
    'shifts': <Object?>[
      for (final ShiftCashReport report in shiftReports) report.toJson(),
    ],
    'devices': <Object?>[
      for (final DeviceSalesReport report in deviceReports) report.toJson(),
    ],
    'discrepancies': <Object?>[
      for (final DiscrepancyEntry entry in discrepancies) entry.toJson(),
    ],
    'sync_discrepancies': <Object?>[
      for (final SyncDiscrepancyEntry entry in syncDiscrepancies)
        entry.toJson(),
    ],
    'packaging_sales': <Object?>[
      for (final PackagingSalesRow row in packagingSales) row.toJson(),
    ],
    'packaging_sales_totals': packagingSalesTotals.toJson(),
    'inventory_summary': <Object?>[
      for (final PackagingInventoryRow row in inventorySummary) row.toJson(),
    ],
  };
}
