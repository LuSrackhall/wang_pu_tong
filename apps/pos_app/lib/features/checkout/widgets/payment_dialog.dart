// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'package:ledger_core/ledger_core.dart';

import '../domain/checkout_models.dart';
import '../../products/product_formatters.dart';

/// 结账收款对话框的提交内容。
class PaymentDialogResult {
  const PaymentDialogResult({required this.operatorId, required this.payments});

  final String operatorId;
  final List<CheckoutPayment> payments;
}

/// 弹出结账收款对话框；取消时返回 null。
///
/// [operatorId] 为默认操作人，通常取当前开班操作员；为空时回退为「店员」。
Future<PaymentDialogResult?> showCheckoutPaymentDialog(
  BuildContext context, {
  required Money total,
  String? operatorId,
}) {
  return showDialog<PaymentDialogResult>(
    context: context,
    builder: (BuildContext context) =>
        _CheckoutPaymentDialog(total: total, operatorId: operatorId),
  );
}

class _PaymentRow {
  _PaymentRow({required this.method, required this.controller});

  String method;
  final TextEditingController controller;
}

class _CheckoutPaymentDialog extends StatefulWidget {
  const _CheckoutPaymentDialog({required this.total, this.operatorId});

  final Money total;
  final String? operatorId;

  @override
  State<_CheckoutPaymentDialog> createState() => _CheckoutPaymentDialogState();
}

class _CheckoutPaymentDialogState extends State<_CheckoutPaymentDialog> {
  late final List<_PaymentRow> _rows;
  late final TextEditingController _operatorController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final String operator = widget.operatorId?.trim() ?? '';
    _operatorController = TextEditingController(
      text: operator.isEmpty ? '店员' : operator,
    );
    _rows = <_PaymentRow>[
      _PaymentRow(
        method: PaymentMethods.cash,
        controller: TextEditingController(
          text: widget.total.toStringAsFixed(2),
        ),
      ),
    ];
  }

  @override
  void dispose() {
    _operatorController.dispose();
    for (final row in _rows) {
      row.controller.dispose();
    }
    super.dispose();
  }

  Money get _enteredTotal {
    Money sum = Money.zero;
    for (final row in _rows) {
      sum += Money.tryParseYuan(row.controller.text.trim()) ?? Money.zero;
    }
    return sum;
  }

  Money get _remaining => widget.total - _enteredTotal;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('结账收款'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '应收金额：${formatMoney(widget.total)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const ValueKey<String>('checkout-payment-operator'),
              controller: _operatorController,
              onChanged: (_) => setState(() => _errorText = null),
              decoration: const InputDecoration(
                labelText: '操作人',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            for (var index = 0; index < _rows.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      flex: 3,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey<String>('checkout-payment-method-$index'),
                        initialValue: _rows[index].method,
                        decoration: const InputDecoration(
                          labelText: '支付方式',
                          border: OutlineInputBorder(),
                        ),
                        items: <DropdownMenuItem<String>>[
                          for (final method in PaymentMethods.all)
                            DropdownMenuItem<String>(
                              value: method,
                              child: Text(PaymentMethods.label(method)),
                            ),
                        ],
                        onChanged: (String? value) {
                          if (value != null) {
                            setState(() {
                              _rows[index].method = value;
                              _errorText = null;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        key: ValueKey<String>('checkout-payment-amount-$index'),
                        controller: _rows[index].controller,
                        decoration: const InputDecoration(
                          labelText: '收款金额',
                          prefixText: '¥ ',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() => _errorText = null),
                      ),
                    ),
                    if (_rows.length > 1)
                      IconButton(
                        key: ValueKey<String>('checkout-payment-remove-$index'),
                        tooltip: '移除支付方式',
                        onPressed: () {
                          setState(() {
                            final removed = _rows.removeAt(index);
                            removed.controller.dispose();
                            _errorText = null;
                          });
                        },
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                  ],
                ),
              ),
            TextButton.icon(
              key: const ValueKey<String>('checkout-payment-add'),
              onPressed: _addPaymentRow,
              icon: const Icon(Icons.add),
              label: const Text('添加支付方式'),
            ),
            const SizedBox(height: 8),
            Text(
              '已收 ${formatMoney(_enteredTotal)} · 剩余 ${formatMoney(_remaining)}',
              key: const ValueKey<String>('checkout-payment-remaining'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('checkout-payment-confirm'),
          onPressed: _submit,
          child: const Text('完成收款'),
        ),
      ],
    );
  }

  void _addPaymentRow() {
    final remaining = _remaining;
    setState(() {
      _errorText = null;
      _rows.add(
        _PaymentRow(
          method: PaymentMethods.wechat,
          controller: TextEditingController(
            text: remaining.cents > 0 ? remaining.toStringAsFixed(2) : '',
          ),
        ),
      );
    });
  }

  void _submit() {
    final operator = _operatorController.text.trim();
    if (operator.isEmpty) {
      setState(() => _errorText = '请输入操作人');
      return;
    }
    final payments = <CheckoutPayment>[];
    for (final row in _rows) {
      final amount = Money.tryParseYuan(row.controller.text.trim());
      if (amount == null || amount.cents <= 0) {
        setState(() => _errorText = '请填写大于 0 的收款金额');
        return;
      }
      payments.add(CheckoutPayment(method: row.method, amount: amount));
    }
    if (_enteredTotal != widget.total) {
      setState(() => _errorText = '收款金额合计必须等于应收金额');
      return;
    }
    Navigator.of(
      context,
    ).pop(PaymentDialogResult(operatorId: operator, payments: payments));
  }
}
