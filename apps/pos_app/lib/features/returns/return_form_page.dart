// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_formatters.dart';
import '../checkout/domain/checkout_models.dart';
import 'application/returns_controller.dart';
import 'domain/return_models.dart';

/// 按原单发起退货的表单页。
class ReturnFormPage extends ConsumerStatefulWidget {
  const ReturnFormPage({super.key, required this.saleId});

  final String saleId;

  @override
  ConsumerState<ReturnFormPage> createState() => _ReturnFormPageState();
}

class _ReturnFormPageState extends ConsumerState<ReturnFormPage> {
  final Map<String, TextEditingController> _qtyControllers =
      <String, TextEditingController>{};
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  final TextEditingController _authorizerController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _refundMethod = PaymentMethods.cash;
  String? _initializedSaleId;
  String? _errorText;
  bool _busy = false;

  @override
  void dispose() {
    for (final TextEditingController controller in _qtyControllers.values) {
      controller.dispose();
    }
    _reasonController.dispose();
    _operatorController.dispose();
    _authorizerController.dispose();
    _pinController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _revealAuthorization() async {
    if (!_scrollController.hasClients) {
      return;
    }
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _ensureControllers(SaleReturnView view) {
    if (_initializedSaleId == view.sale.saleId) {
      return;
    }
    for (final TextEditingController controller in _qtyControllers.values) {
      controller.dispose();
    }
    _qtyControllers.clear();
    for (final ReturnableLine line in view.lines) {
      if (!line.canReturn) {
        continue;
      }
      _qtyControllers[line.lineId] = TextEditingController(
        text: _formatQty(line.remainingQty),
      );
    }
    _initializedSaleId = view.sale.saleId;
  }

  Future<void> _submit(SaleReturnView view) async {
    final Map<String, num> quantities = <String, num>{};
    for (final ReturnableLine line in view.lines) {
      final TextEditingController? controller = _qtyControllers[line.lineId];
      if (controller == null) {
        continue;
      }
      final String text = controller.text.trim();
      if (text.isEmpty) {
        continue;
      }
      final num? qty = num.tryParse(text);
      if (qty == null) {
        setState(() => _errorText = '商品「${line.line.name}」退货数量格式不正确');
        return;
      }
      if (qty > 0) {
        quantities[line.lineId] = qty;
      }
    }
    if (quantities.isEmpty) {
      setState(() => _errorText = '请填写至少一件商品的退货数量');
      return;
    }
    if (_authorizerController.text.trim().isEmpty ||
        _pinController.text.trim().isEmpty) {
      setState(() => _errorText = '此操作需管理授权：请填写授权人与管理授权码');
      await _revealAuthorization();
      return;
    }

    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      final ReturnAudit audit = await ref
          .read(returnsProvider.notifier)
          .commitReturn(
            saleId: widget.saleId,
            quantities: quantities,
            refundMethod: _refundMethod,
            reason: _reasonController.text,
            operatorId: _operatorController.text,
            authorizedBy: _authorizerController.text,
            authorizationCode: _pinController.text,
          );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop<ReturnAudit>(audit);
    } on ReturnsException catch (error) {
      setState(() {
        _busy = false;
        _errorText = error.message;
      });
      await _revealAuthorization();
    } catch (error) {
      setState(() {
        _busy = false;
        _errorText = '$error';
      });
      await _revealAuthorization();
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<SaleReturnView?> view = ref.watch(
      saleReturnViewProvider(widget.saleId),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('发起退货')),
      body: view.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            Center(child: Text('加载原单失败：$error', textAlign: TextAlign.center)),
        data: (SaleReturnView? data) {
          if (data == null) {
            return const Center(child: Text('原收银单不存在'));
          }
          _ensureControllers(data);
          return _buildForm(data);
        },
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    '此操作需管理授权',
                    key: const ValueKey<String>('return-auth-hint'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton(
                    key: const ValueKey<String>('return-auth-hint-action'),
                    onPressed: _revealAuthorization,
                    child: const Text('去填写'),
                  ),
                ],
              ),
              FilledButton(
                key: const ValueKey<String>('return-submit'),
                onPressed: _busy || view.value == null
                    ? null
                    : () => _submit(view.value!),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('确认退货'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForm(SaleReturnView view) {
    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '原单 ${_shortId(view.sale.saleId)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatDateTime(view.sale.occurredAt)} · '
                  '合计 ${formatMoney(view.sale.total)} · '
                  '操作人 ${view.sale.operatorId}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Column(
          key: const ValueKey<String>('return-auth-section'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('管理授权', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '此操作需管理授权：请填写授权人与管理授权码',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            TextField(
              key: const ValueKey<String>('return-authorized-by-field'),
              controller: _authorizerController,
              decoration: const InputDecoration(
                labelText: '授权人',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('return-pin-field'),
              controller: _pinController,
              decoration: const InputDecoration(
                labelText: '管理授权码',
                border: OutlineInputBorder(),
              ),
              obscureText: true,
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                key: const ValueKey<String>('return-form-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text('选择退货商品', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        for (final ReturnableLine line in view.lines)
          if (line.canReturn) _buildLineField(line),
        const SizedBox(height: 8),
        Text('退款与留痕', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: const ValueKey<String>('return-refund-method'),
          initialValue: _refundMethod,
          decoration: const InputDecoration(
            labelText: '退款方式',
            border: OutlineInputBorder(),
          ),
          items: <DropdownMenuItem<String>>[
            for (final String method in PaymentMethods.all)
              DropdownMenuItem<String>(
                value: method,
                child: Text(PaymentMethods.label(method)),
              ),
          ],
          onChanged: (String? value) {
            if (value != null) {
              setState(() => _refundMethod = value);
            }
          },
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey<String>('return-reason-field'),
          controller: _reasonController,
          decoration: const InputDecoration(
            labelText: '退货原因',
            border: OutlineInputBorder(),
          ),
          maxLines: 2,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey<String>('return-operator-field'),
          controller: _operatorController,
          decoration: const InputDecoration(
            labelText: '操作人',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Widget _buildLineField(ReturnableLine line) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(saleLineDisplayName(line.line)),
                  const SizedBox(height: 4),
                  Text(
                    'SKU ${line.line.sku} · 单价 ${formatMoney(line.line.unitPrice)}'
                    ' · 可退 ${_formatQty(line.remainingQty)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 110,
              child: TextField(
                key: ValueKey<String>('return-qty-field-${line.lineId}'),
                controller: _qtyControllers[line.lineId],
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: const InputDecoration(
                  labelText: '退货数量',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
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
