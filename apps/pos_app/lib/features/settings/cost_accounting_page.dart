// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../stock/application/stock_controller.dart';
import '../stock/data/stock_repository.dart';

/// 成本核算（可选）页：`cost_accounting_enabled` 控制的可选模块。
///
/// 只读展示进货单 total_paid_cents 累计与按库存单位的简单平均，不写回
/// 商品档案、不做毛利表。
class CostAccountingPage extends ConsumerWidget {
  const CostAccountingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<bool> enabled = ref.watch(costAccountingEnabledProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('成本核算（可选）')),
      body: enabled.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('成本核算设置加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (bool on) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Card(
              child: SwitchListTile(
                key: const ValueKey<String>('cost-accounting-enabled-switch'),
                title: const Text('启用成本核算'),
                subtitle: Text(on ? '已启用（只读汇总）' : '默认关闭'),
                value: on,
                onChanged: (bool value) async {
                  await ref
                      .read(stockProvider.notifier)
                      .setCostAccountingEnabled(value);
                },
              ),
            ),
            if (!on)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '成本核算为可选模块，默认关闭。开启后只读汇总进货单实付总额与按库存单位的简单平均，不写回商品档案、不做毛利表。',
                ),
              ),
            if (on) const _CostAccountingSummaryView(),
          ],
        ),
      ),
    );
  }
}

class _CostAccountingSummaryView extends ConsumerWidget {
  const _CostAccountingSummaryView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<CostAccountingSummary> summary = ref.watch(
      costAccountingSummaryProvider,
    );
    return summary.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (Object error, StackTrace stackTrace) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text('成本核算汇总加载失败：$error', textAlign: TextAlign.center),
      ),
      data: (CostAccountingSummary data) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '实付总额累计：¥${(data.totalPaidCents / 100).toStringAsFixed(2)}',
                key: const ValueKey<String>('cost-accounting-total-paid'),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('按库存单位简单平均（只读）'),
          ),
          if (data.rows.isEmpty)
            const Text('暂无进货单')
          else
            for (final StockUnitCostAverage row in data.rows)
              Card(
                child: ListTile(
                  title: Text(
                    row.productName.isEmpty ? row.stockUnitId : row.productName,
                  ),
                  subtitle: Text(
                    '${row.unit} · 进货 ${row.totalQty} · '
                    '平均 ¥${(row.averageCents / 100).toStringAsFixed(2)}',
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
