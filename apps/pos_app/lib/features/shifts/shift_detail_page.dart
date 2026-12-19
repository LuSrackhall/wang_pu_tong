// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/shift_controller.dart';

/// 班次详情页：展示单个班次的标识、时间与金额明细。
class ShiftDetailPage extends ConsumerWidget {
  const ShiftDetailPage({super.key, required this.shiftId});

  final String shiftId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ShiftRecord>> shifts = ref.watch(shiftsProvider);
    final AsyncValue<ShiftReport?> report = ref.watch(
      shiftReportProvider(shiftId),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('班次详情')),
      body: shifts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            Center(child: Text('班次加载失败：$error')),
        data: (List<ShiftRecord> list) {
          final ShiftRecord? shift = list
              .where((ShiftRecord item) => item.shiftId == shiftId)
              .firstOrNull;
          if (shift == null) {
            return const Center(child: Text('班次不存在'));
          }
          final ShiftReport? summary = report.value;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                key: const ValueKey<String>('shift-detail-summary'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '班次 ${shift.shiftId}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      _ShiftDetailRow(label: '班次 ID', value: shift.shiftId),
                      _ShiftDetailRow(
                        label: '状态',
                        value: shift.closed ? '已关班' : '进行中',
                      ),
                      _ShiftDetailRow(label: '操作员', value: shift.operatorId),
                      _ShiftDetailRow(
                        label: '开班时间',
                        value: shift.openedAt.toLocal().toString(),
                      ),
                      if (shift.closed)
                        _ShiftDetailRow(
                          label: '关班时间',
                          value: shift.closedAt!.toLocal().toString(),
                        ),
                      const SizedBox(height: 8),
                      _ShiftDetailRow(
                        label: '开班现金',
                        value: shift.openingCash.toStringAsFixed(2),
                      ),
                      _ShiftDetailRow(
                        label: '应有现金',
                        value: summary == null
                            ? '—'
                            : summary.expectedCash.toStringAsFixed(2),
                      ),
                      _ShiftDetailRow(
                        label: '实收现金',
                        value: shift.closingCash?.toStringAsFixed(2) ?? '—',
                      ),
                      _ShiftDetailRow(
                        label: '现金差异',
                        value:
                            shift.reportedVariance?.toStringAsFixed(2) ?? '—',
                      ),
                    ],
                  ),
                ),
              ),
              if (summary != null) ...<Widget>[
                const SizedBox(height: 8),
                Card(
                  key: const ValueKey<String>('shift-detail-sales'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '销售汇总',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        _ShiftDetailRow(
                          label: '销售额',
                          value: summary.sales.grossSales.toStringAsFixed(2),
                        ),
                        _ShiftDetailRow(
                          label: '退货',
                          value: summary.sales.returnsTotal.toStringAsFixed(2),
                        ),
                        _ShiftDetailRow(
                          label: '冲正',
                          value: summary.sales.voidsTotal.toStringAsFixed(2),
                        ),
                        _ShiftDetailRow(
                          label: '净销售',
                          value: summary.sales.netSales.toStringAsFixed(2),
                        ),
                        _ShiftDetailRow(
                          label: '笔数',
                          value:
                              '${summary.sales.saleCount} 收 / '
                              '${summary.sales.returnCount} 退 / '
                              '${summary.sales.voidCount} 冲',
                        ),
                        _ShiftDetailRow(
                          label: '支付方式',
                          value: _paymentText(summary.sales.paymentTotals),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ShiftDetailRow extends StatelessWidget {
  const _ShiftDetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

String _paymentText(Map<String, Money> totals) {
  if (totals.isEmpty) {
    return '无';
  }
  final List<String> methods = totals.keys.toList()..sort();
  return methods
      .map(
        (String method) =>
            '${_paymentLabel(method)} ${totals[method]!.toStringAsFixed(2)}',
      )
      .join(' / ');
}

String _paymentLabel(String method) {
  return switch (method) {
    'cash' => '现金',
    'wechat' => '微信',
    'alipay' => '支付宝',
    'card' => '银行卡',
    _ => method,
  };
}
