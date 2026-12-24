// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_core/ledger_core.dart';

import '../product_formatters.dart';

/// 改价对话框的提交内容。
class PriceChangeRequest {
  const PriceChangeRequest({required this.newPrice, required this.operatorId});

  final Money newPrice;
  final String operatorId;
}

/// 弹出改价对话框；取消时返回 null。
Future<PriceChangeRequest?> showPriceChangeDialog(
  BuildContext context, {
  required StockUnitRecord stockUnit,
}) {
  return showDialog<PriceChangeRequest>(
    context: context,
    builder: (BuildContext context) => _PriceChangeDialog(stockUnit: stockUnit),
  );
}

class _PriceChangeDialog extends StatefulWidget {
  const _PriceChangeDialog({required this.stockUnit});

  final StockUnitRecord stockUnit;

  @override
  State<_PriceChangeDialog> createState() => _PriceChangeDialogState();
}

class _PriceChangeDialogState extends State<_PriceChangeDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _priceController;
  late final TextEditingController _operatorController;

  @override
  void initState() {
    super.initState();
    _priceController = TextEditingController();
    _operatorController = TextEditingController(text: '店主');
  }

  @override
  void dispose() {
    _priceController.dispose();
    _operatorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('改价'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '当前售价：${formatMoney(widget.stockUnit.price)}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey<String>('price-change-price-field'),
              controller: _priceController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '新售价',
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
              key: const ValueKey<String>('price-change-operator-field'),
              controller: _operatorController,
              decoration: const InputDecoration(
                labelText: '操作人',
                border: OutlineInputBorder(),
              ),
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入操作人' : null,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('price-change-confirm'),
          onPressed: _submit,
          child: const Text('确认改价'),
        ),
      ],
    );
  }

  String? _validatePrice(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入新售价';
    }
    final price = Money.tryParseYuan(text);
    if (price == null) {
      return '请输入有效金额';
    }
    if (price.isNegative) {
      return '售价不能为负数';
    }
    if (price == widget.stockUnit.price) {
      return '新价格与当前价格相同';
    }
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    Navigator.of(context).pop(
      PriceChangeRequest(
        newPrice: Money.tryParseYuan(_priceController.text.trim())!,
        operatorId: _operatorController.text.trim(),
      ),
    );
  }
}
