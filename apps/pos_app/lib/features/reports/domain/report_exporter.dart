import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import 'report_models.dart';

/// 将报表导出为 JSON 与 CSV 文本，供财务或老板人工核对。
class ReportExporter {
  const ReportExporter();

  /// 完整报表 JSON（UTF-8 文本）。
  String encodeJson(ReportBundle bundle) {
    return const JsonEncoder.withIndent('  ').convert(bundle.toJson());
  }

  /// 生成一组 CSV 文件：文件名 -> CSV 文本。
  ///
  /// 每个 CSV 以 UTF-8 BOM 开头，便于表格软件直接打开中文内容。
  Map<String, String> exportCsvFiles(ReportBundle bundle) {
    return <String, String>{
      'totals.csv': _totalsCsv(bundle),
      'daily.csv': _dailyCsv(bundle),
      'shifts.csv': _shiftsCsv(bundle),
      'devices.csv': _devicesCsv(bundle),
      'payments.csv': _paymentsCsv(bundle),
      'discrepancies.csv': _discrepanciesCsv(bundle),
      'sync_discrepancies.csv': _syncDiscrepanciesCsv(bundle),
    };
  }

  String _totalsCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>[
        'scope',
        'gross_sales',
        'returns_total',
        'voids_total',
        'net_sales',
        'sale_count',
        'return_count',
        'void_count',
      ],
      <Object?>[
        'overall',
        _money(bundle.totals.grossSales),
        _money(bundle.totals.returnsTotal),
        _money(bundle.totals.voidsTotal),
        _money(bundle.totals.netSales),
        bundle.totals.saleCount,
        bundle.totals.returnCount,
        bundle.totals.voidCount,
      ],
    ]);
  }

  String _dailyCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>[
        'date',
        'gross_sales',
        'returns_total',
        'voids_total',
        'net_sales',
        'sale_count',
        'return_count',
        'void_count',
      ],
      for (final DailySalesReport report in bundle.dailyReports)
        <Object?>[
          report.date,
          _money(report.totals.grossSales),
          _money(report.totals.returnsTotal),
          _money(report.totals.voidsTotal),
          _money(report.totals.netSales),
          report.totals.saleCount,
          report.totals.returnCount,
          report.totals.voidCount,
        ],
    ]);
  }

  String _shiftsCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>[
        'shift_id',
        'operator_id',
        'status',
        'opened_at',
        'closed_at',
        'opening_cash',
        'gross_sales',
        'returns_total',
        'voids_total',
        'net_sales',
        'sale_count',
        'return_count',
        'void_count',
        'expected_cash',
        'closing_cash',
        'variance',
        'reported_expected_cash',
        'reported_variance',
      ],
      for (final ShiftCashReport report in bundle.shiftReports)
        <Object?>[
          report.shiftId,
          report.operatorId,
          report.closed ? 'closed' : 'open',
          report.openedAt.toUtc().toIso8601String(),
          report.closedAt?.toUtc().toIso8601String(),
          _money(report.openingCash),
          _money(report.totals.grossSales),
          _money(report.totals.returnsTotal),
          _money(report.totals.voidsTotal),
          _money(report.totals.netSales),
          report.totals.saleCount,
          report.totals.returnCount,
          report.totals.voidCount,
          _money(report.expectedCash),
          _optionalMoney(report.closingCash),
          _optionalMoney(report.variance),
          _optionalMoney(report.reportedExpectedCash),
          _optionalMoney(report.reportedVariance),
        ],
    ]);
  }

  String _devicesCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>[
        'device_id',
        'gross_sales',
        'returns_total',
        'voids_total',
        'net_sales',
        'sale_count',
        'return_count',
        'void_count',
      ],
      for (final DeviceSalesReport report in bundle.deviceReports)
        <Object?>[
          report.deviceId,
          _money(report.totals.grossSales),
          _money(report.totals.returnsTotal),
          _money(report.totals.voidsTotal),
          _money(report.totals.netSales),
          report.totals.saleCount,
          report.totals.returnCount,
          report.totals.voidCount,
        ],
    ]);
  }

  String _paymentsCsv(ReportBundle bundle) {
    final List<List<Object?>> rows = <List<Object?>>[
      const <Object?>['scope', 'scope_id', 'method', 'amount'],
    ];
    void addRows(String scope, String scopeId, Map<String, Money> totals) {
      final List<String> methods = totals.keys.toList()..sort();
      for (final String method in methods) {
        rows.add(<Object?>[scope, scopeId, method, _money(totals[method]!)]);
      }
    }

    addRows('overall', 'all', bundle.totals.paymentTotals);
    for (final DailySalesReport report in bundle.dailyReports) {
      addRows('daily', report.date, report.totals.paymentTotals);
    }
    for (final ShiftCashReport report in bundle.shiftReports) {
      addRows('shift', report.shiftId, report.totals.paymentTotals);
    }
    for (final DeviceSalesReport report in bundle.deviceReports) {
      addRows('device', report.deviceId, report.totals.paymentTotals);
    }
    return _renderCsv(rows);
  }

  String _discrepanciesCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>[
        'code',
        'severity',
        'reference_id',
        'message',
        'expected',
        'actual',
        'delta',
      ],
      for (final DiscrepancyEntry entry in bundle.discrepancies)
        <Object?>[
          entry.code,
          entry.severity.wireName,
          entry.referenceId,
          entry.message,
          _optionalMoney(entry.expected),
          _optionalMoney(entry.actual),
          _optionalMoney(entry.delta),
        ],
    ]);
  }

  String _syncDiscrepanciesCsv(ReportBundle bundle) {
    return _renderCsv(<List<Object?>>[
      const <Object?>['device_id', 'start_seq', 'end_seq', 'missing_count'],
      for (final SyncDiscrepancyEntry entry in bundle.syncDiscrepancies)
        <Object?>[
          entry.deviceId,
          entry.startSeq,
          entry.endSeq,
          entry.missingCount,
        ],
    ]);
  }

  String _renderCsv(List<List<Object?>> rows) {
    final StringBuffer buffer = StringBuffer('﻿');
    for (final List<Object?> row in rows) {
      buffer.writeln(row.map(_csvCell).join(','));
    }
    return buffer.toString();
  }

  String _csvCell(Object? value) {
    final String text = value == null ? '' : value.toString();
    final bool needsQuotes =
        text.contains(',') ||
        text.contains('"') ||
        text.contains('\n') ||
        text.contains('\r');
    if (!needsQuotes) {
      return text;
    }
    return '"${text.replaceAll('"', '""')}"';
  }

  static String _money(Money value) => value.toStringAsFixed(2);

  static String _optionalMoney(Money? value) =>
      value == null ? '' : value.toStringAsFixed(2);
}
