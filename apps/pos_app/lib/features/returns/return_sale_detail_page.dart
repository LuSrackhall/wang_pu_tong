// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../checkout/domain/checkout_models.dart';
import '../products/product_formatters.dart';
import 'application/returns_controller.dart';
import 'domain/return_models.dart';
import 'return_form_page.dart';
import 'widgets/return_status_chip.dart';
import 'widgets/void_sale_dialog.dart';

/// 单张收银单的退货/冲正详情页。
class ReturnSaleDetailPage extends ConsumerWidget {
  const ReturnSaleDetailPage({super.key, required this.saleId});

  final String saleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<SaleReturnView?> view = ref.watch(
      saleReturnViewProvider(saleId),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('退货与冲正')),
      body: view.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('加载收银单失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (SaleReturnView? data) => data == null
            ? const Center(child: Text('收银单不存在'))
            : _SaleDetailBody(view: data),
      ),
    );
  }
}

class _SaleDetailBody extends ConsumerWidget {
  const _SaleDetailBody({required this.view});

  final SaleReturnView view;

  Future<void> _openReturnForm(BuildContext context, WidgetRef ref) async {
    final ReturnAudit? audit = await Navigator.of(context).push<ReturnAudit>(
      MaterialPageRoute<ReturnAudit>(
        builder: (_) => ReturnFormPage(saleId: view.sale.saleId),
      ),
    );
    if (audit == null || !context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('退货成功：退款 ${formatMoney(audit.total)}')),
    );
  }

  Future<void> _voidSale(BuildContext context, WidgetRef ref) async {
    final VoidSaleRequest? request = await showVoidSaleDialog(context);
    if (request == null || !context.mounted) {
      return;
    }
    try {
      await ref
          .read(returnsProvider.notifier)
          .voidSale(
            saleId: view.sale.saleId,
            reason: request.reason,
            operatorId: request.operatorId,
            authorizedBy: request.authorizedBy,
            authorizationCode: request.authorizationCode,
          );
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('收银单已作废')));
    } on ReturnsException catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('作废失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool hasActions = view.canReturn || view.canVoid;
    return Column(
      children: <Widget>[
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: <Widget>[
              _SummaryCard(view: view),
              const SizedBox(height: 12),
              Text('原单商品', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              for (final ReturnableLine line in view.lines)
                _LineCard(line: line),
              if (view.voidRecord != null) ...<Widget>[
                const SizedBox(height: 12),
                _VoidInfoCard(record: view.voidRecord!),
              ],
              if (view.returns.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Text('退货记录', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                for (final ReturnAudit record in view.returns)
                  _ReturnHistoryCard(record: record),
              ],
            ],
          ),
        ),
        if (hasActions)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: <Widget>[
                  if (view.canReturn)
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey<String>('return-start-button'),
                        onPressed: () => _openReturnForm(context, ref),
                        icon: const Icon(Icons.keyboard_return),
                        label: const Text('发起退货'),
                      ),
                    ),
                  if (view.canReturn && view.canVoid) const SizedBox(width: 12),
                  if (view.canVoid)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey<String>('return-void-button'),
                        onPressed: () => _voidSale(context, ref),
                        icon: const Icon(Icons.block),
                        label: const Text('作废收银单'),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.view});

  final SaleReturnView view;

  @override
  Widget build(BuildContext context) {
    final SaleRecord sale = view.sale;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '单号 ${_shortId(sale.saleId)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ReturnStatusChip(status: view.status),
              ],
            ),
            const SizedBox(height: 6),
            Text('收银时间：${formatDateTime(sale.occurredAt)}'),
            Text('操作人：${sale.operatorId} · 班次：${sale.shiftId}'),
            Text('原单金额：${formatMoney(sale.total)}'),
            if (view.hasReturns)
              Text('已退金额：${formatMoney(view.returnedTotal)}'),
          ],
        ),
      ),
    );
  }
}

class _LineCard extends StatelessWidget {
  const _LineCard({required this.line});

  final ReturnableLine line;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: ValueKey<String>('return-detail-line-${line.line.productId}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: Text(saleLineDisplayName(line.line))),
                Text(formatMoney(line.line.total)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'SKU ${line.line.sku} · 单价 ${formatMoney(line.line.unitPrice)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '原数量 ${_formatQty(line.line.qty)} · '
              '已退 ${_formatQty(line.returnedQty)} · '
              '可退 ${_formatQty(line.remainingQty)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _VoidInfoCard extends StatelessWidget {
  const _VoidInfoCard({required this.record});

  final SaleVoidAudit record;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      key: const ValueKey<String>('return-void-info'),
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '已作废（冲正）',
              style: TextStyle(
                color: colors.onErrorContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text('原因：${record.reason}'),
            Text(
              '操作人：${record.operatorId}'
              '${record.authorizedBy.isEmpty ? '' : ' · 授权人：${record.authorizedBy}'}',
            ),
            Text('时间：${formatDateTime(record.occurredAt)}'),
          ],
        ),
      ),
    );
  }
}

class _ReturnHistoryCard extends StatelessWidget {
  const _ReturnHistoryCard({required this.record});

  final ReturnAudit record;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: ValueKey<String>('return-history-${record.returnId}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '退货单 ${_shortId(record.returnId)}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Text(
                  formatMoney(record.total),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final SaleLine line in record.lines)
              Text('${saleLineDisplayName(line)} × ${_formatQty(line.qty)}'),
            const SizedBox(height: 4),
            Text(
              '${PaymentMethods.label(record.refundMethod)}退款 · '
              '${formatDateTime(record.occurredAt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '操作人：${record.operatorId}'
              '${record.authorizedBy.isEmpty ? '' : ' · 授权人：${record.authorizedBy}'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '原因：${record.reason}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

String _formatQty(num value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}

String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);
