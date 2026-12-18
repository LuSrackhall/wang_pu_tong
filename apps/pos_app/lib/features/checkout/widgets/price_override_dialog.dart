// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_core/ledger_core.dart';

import '../domain/checkout_models.dart';
import '../../products/product_formatters.dart';

/// 本单优惠价对话框的提交内容。
class PriceOverrideRequest {
  const PriceOverrideRequest({
    required this.newPrice,
    required this.operatorId,
    required this.authorizationCode,
  });

  final Money newPrice;
  final String operatorId;
  final String authorizationCode;
}

/// 弹出购物车本单优惠价对话框；取消时返回 null。
Future<PriceOverrideRequest?> showCheckoutPriceDialog(
  BuildContext context, {
  required CheckoutLine line,
  bool Function(String code)? verifyManagerPin,
}) {
  return showDialog<PriceOverrideRequest>(
    context: context,
    builder: (BuildContext context) =>
        _CheckoutPriceDialog(line: line, verifyManagerPin: verifyManagerPin),
  );
}

class _CheckoutPriceDialog extends StatefulWidget {
  const _CheckoutPriceDialog({required this.line, this.verifyManagerPin});

  final CheckoutLine line;
  final bool Function(String code)? verifyManagerPin;

  @override
  State<_CheckoutPriceDialog> createState() => _CheckoutPriceDialogState();
}

class _CheckoutPriceDialogState extends State<_CheckoutPriceDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _priceController;
  late final TextEditingController _operatorController;
  late final TextEditingController _pinController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _priceController = TextEditingController(
      text: widget.line.unitPrice.toStringAsFixed(2),
    );
    _operatorController = TextEditingController(text: '店主');
    _pinController = TextEditingController();
  }

  @override
  void dispose() {
    _priceController.dispose();
    _operatorController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('本单优惠价（需管理授权）'),
      scrollable: true,
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '仅本单生效，不修改商品档案的售价。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              '${widget.line.name} 当前单价：${formatMoney(widget.line.unitPrice)}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey<String>('checkout-price-field'),
              controller: _priceController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '本单优惠价',
                prefixText: '¥ ',
                border: OutlineInputBorder(),
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validatePrice,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey<String>('checkout-price-operator-field'),
              controller: _operatorController,
              decoration: const InputDecoration(
                labelText: '授权人',
                border: OutlineInputBorder(),
              ),
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入授权人' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey<String>('checkout-price-pin-field'),
              controller: _pinController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '管理授权码',
                border: OutlineInputBorder(),
              ),
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入管理授权码' : null,
              onChanged: (_) {
                if (_errorText != null) {
                  setState(() => _errorText = null);
                }
              },
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                key: const ValueKey<String>('checkout-price-error'),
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
          key: const ValueKey<String>('checkout-price-confirm'),
          onPressed: _submit,
          child: const Text('确认本单优惠价'),
        ),
      ],
    );
  }

  String? _validatePrice(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入本单优惠价';
    }
    final price = Money.tryParseYuan(text);
    if (price == null) {
      return '请输入有效金额';
    }
    if (price.isNegative) {
      return '单价不能为负数';
    }
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final String authorizationCode = _pinController.text.trim();
    final bool Function(String code)? verifyManagerPin =
        widget.verifyManagerPin;
    if (verifyManagerPin != null && !verifyManagerPin(authorizationCode)) {
      setState(() => _errorText = '管理授权码不正确，本单优惠价未生效');
      return;
    }
    Navigator.of(context).pop(
      PriceOverrideRequest(
        newPrice: Money.tryParseYuan(_priceController.text.trim())!,
        operatorId: _operatorController.text.trim(),
        authorizationCode: authorizationCode,
      ),
    );
  }
}
