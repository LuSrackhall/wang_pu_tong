// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../products/product_formatters.dart';
import '../domain/checkout_models.dart';
import '../domain/receipt.dart';

/// 弹出销售小票详情对话框。
Future<void> showCheckoutReceiptDialog(
  BuildContext context,
  ReceiptDocument receipt,
) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => _CheckoutReceiptDialog(receipt: receipt),
  );
}

class _CheckoutReceiptDialog extends StatelessWidget {
  const _CheckoutReceiptDialog({required this.receipt});

  final ReceiptDocument receipt;

  @override
  Widget build(BuildContext context) {
    final String paymentText = receipt.payments
        .map(
          (CheckoutPayment payment) =>
              '${PaymentMethods.label(payment.method)} ${formatMoney(payment.amount)}',
        )
        .join('、');
    return AlertDialog(
      key: const ValueKey<String>('checkout-receipt-dialog'),
      title: const Text('销售小票'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('小票单号：${receipt.saleId}'),
              const SizedBox(height: 4),
              Text(
                '操作人：${receipt.operatorId} · ${formatDateTime(receipt.createdAt)}',
              ),
              const Divider(height: 20),
              for (final ReceiptLine line in receipt.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(line.name),
                            Text(
                              '${line.sku} · ${line.qty} × ${formatMoney(line.unitPrice)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Text(formatMoney(line.total)),
                    ],
                  ),
                ),
              const Divider(height: 20),
              Text(
                '合计 ${formatMoney(receipt.total)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text('支付方式：$paymentText'),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('checkout-receipt-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
