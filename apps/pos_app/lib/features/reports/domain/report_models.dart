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
  };
}
