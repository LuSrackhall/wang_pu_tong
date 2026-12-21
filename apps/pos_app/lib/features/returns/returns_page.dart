// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../products/product_formatters.dart';
import 'application/returns_controller.dart';
import 'data/returns_repository_provider.dart';
import 'domain/return_models.dart';
import 'return_sale_detail_page.dart';
import 'widgets/return_status_chip.dart';

/// 退货与冲正入口页：列出全部收银单及其退货状态。
class ReturnsPage extends ConsumerWidget {
  const ReturnsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<SaleReturnView>> sales = ref.watch(returnsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('退货与冲正'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('returns-refresh'),
            tooltip: '刷新',
            onPressed: () {
              ref.invalidate(returnsRepositoryProvider);
              ref.invalidate(returnsProvider);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: sales.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => _ReturnsErrorView(
          message: '$error',
          onRetry: () {
            ref.invalidate(returnsRepositoryProvider);
            ref.invalidate(returnsProvider);
          },
        ),
        data: (List<SaleReturnView> list) => list.isEmpty
            ? const _ReturnsEmptyView()
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: list.length,
                itemBuilder: (BuildContext context, int index) =>
                    _SaleTile(view: list[index]),
              ),
      ),
    );
  }
}

class _SaleTile extends StatelessWidget {
  const _SaleTile({required this.view});

  final SaleReturnView view;

  @override
  Widget build(BuildContext context) {
    final SaleRecord sale = view.sale;
    final String title = sale.lines.isEmpty
        ? '收银单 ${_shortId(sale.saleId)}'
        : '${saleLineDisplayName(sale.lines.first)} 等 ${sale.lines.length} 项';
    return Card(
      child: ListTile(
        key: ValueKey<String>('returns-sale-tile-${sale.saleId}'),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => ReturnSaleDetailPage(saleId: sale.saleId),
          ),
        ),
        leading: const CircleAvatar(child: Icon(Icons.assignment_return)),
        title: Text(title),
        subtitle: Text(
          '单号 ${_shortId(sale.saleId)} · ${formatDateTime(sale.occurredAt)}\n'
          '${formatMoney(sale.total)} · 操作人 ${sale.operatorId}',
        ),
        isThreeLine: true,
        trailing: ReturnStatusChip(status: view.status),
      ),
    );
  }
}

class _ReturnsEmptyView extends StatelessWidget {
  const _ReturnsEmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.receipt_long_outlined, size: 64),
            const SizedBox(height: 16),
            Text('暂无可退收银单', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '请先在收银页完成一笔收银，再按原单发起退货或冲正。',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReturnsErrorView extends StatelessWidget {
  const _ReturnsErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 64),
            const SizedBox(height: 16),
            Text('退货数据加载失败', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}

String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);
