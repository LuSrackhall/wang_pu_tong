// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_core/ledger_core.dart';

/// 关班成功后的结果摘要面板：成功提示、实收/差异金额与班次汇总。
class ShiftCloseResultPanel extends StatelessWidget {
  const ShiftCloseResultPanel({
    super.key,
    required this.report,
    required this.onDismiss,
  });

  final ShiftReport report;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ShiftRecord shift = report.shift;
    final num expectedCash = shift.reportedExpectedCash ?? report.expectedCash;
    final num closingCash = shift.closingCash ?? 0;
    final num variance = shift.reportedVariance ?? closingCash - expectedCash;
    final SalesSummary sales = report.sales;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Card(
        key: const ValueKey<String>('shift-close-result-panel'),
        color: Theme.of(context).colorScheme.secondaryContainer,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.check_circle,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '关班成功',
                    key: const ValueKey<String>('shift-close-result-title'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '班次 ${_shortId(shift.shiftId)} · 操作员 ${shift.operatorId}',
                key: const ValueKey<String>('shift-close-result-shift'),
              ),
              const SizedBox(height: 4),
              Text(
                '班次汇总：应有现金 ${_money(expectedCash)} · '
                '实收现金 ${_money(closingCash)} · '
                '现金差异 ${_money(variance)}',
                key: const ValueKey<String>('shift-close-result-summary'),
              ),
              const SizedBox(height: 2),
              Text(
                '销售汇总：销售 ${_money(sales.grossSales)} · '
                '退货 ${_money(sales.returnsTotal)} · '
                '冲正 ${_money(sales.voidsTotal)} · '
                '净销售 ${_money(sales.netSales)} · '
                '销售 ${sales.saleCount} 笔',
                key: const ValueKey<String>('shift-close-result-sales'),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('shift-close-result-dismiss'),
                    onPressed: onDismiss,
                    child: const Text('知道了'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);

String _money(num value) =>
    (value.abs() < 0.005 ? 0 : value).toStringAsFixed(2);
