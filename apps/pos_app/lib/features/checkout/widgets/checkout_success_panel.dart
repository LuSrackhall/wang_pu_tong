// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../products/product_formatters.dart';
import '../data/checkout_repository.dart';
import '../domain/checkout_models.dart';

/// 结账成功后的收款确认面板：成功提示、收款流水号、找零与查看小票入口。
class CheckoutSuccessPanel extends StatelessWidget {
  const CheckoutSuccessPanel({
    super.key,
    required this.commit,
    required this.onViewReceipt,
    required this.onDismiss,
  });

  final CommitSaleResult commit;
  final VoidCallback onViewReceipt;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final receipt = commit.receipt;
    final Money paid = receipt.payments.fold<Money>(
      Money.zero,
      (Money sum, CheckoutPayment payment) => sum + payment.amount,
    );
    final Money change = paid - receipt.total;
    final String paymentText = receipt.payments
        .map(
          (CheckoutPayment payment) =>
              '${PaymentMethods.label(payment.method)} ${formatMoney(payment.amount)}',
        )
        .join('、');
    return Card(
      key: const ValueKey<String>('checkout-success-panel'),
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
                  '收款成功',
                  key: const ValueKey<String>('checkout-success-title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '收款流水号：${commit.saleId}',
              key: const ValueKey<String>('checkout-success-sale-id'),
            ),
            const SizedBox(height: 2),
            Text(
              '应收 ${formatMoney(receipt.total)} · 实收 ${formatMoney(paid)}'
              ' · 找零 ${formatMoney(change)}',
              key: const ValueKey<String>('checkout-success-change'),
            ),
            const SizedBox(height: 2),
            Text('支付方式：$paymentText'),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton.icon(
                  key: const ValueKey<String>('checkout-success-view-receipt'),
                  onPressed: onViewReceipt,
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('查看小票'),
                ),
                TextButton(
                  key: const ValueKey<String>('checkout-success-dismiss'),
                  onPressed: onDismiss,
                  child: const Text('继续收银'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
