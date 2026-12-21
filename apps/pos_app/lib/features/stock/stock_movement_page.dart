// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';

/// 库存变动录入页：入库、出库或盘点。
class StockMovementPage extends ConsumerStatefulWidget {
  const StockMovementPage({super.key, this.productId, this.initialDirection});

  final String? productId;
  final StockDirection? initialDirection;

  @override
  ConsumerState<StockMovementPage> createState() => _StockMovementPageState();
}

class _StockMovementPageState extends ConsumerState<StockMovementPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _qtyController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _referenceController = TextEditingController();
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  final TextEditingController _authorizerController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();
  final Map<String, TextEditingController> _stocktakeControllers =
      <String, TextEditingController>{};
  String? _productId;
  String? _formId;
  late StockDirection _direction;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _productId = widget.productId;
    _direction = widget.initialDirection ?? StockDirection.inbound;
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _reasonController.dispose();
    _referenceController.dispose();
    _operatorController.dispose();
    _authorizerController.dispose();
    _pinController.dispose();
    for (final controller in _stocktakeControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<StockItem>> items = ref.watch(stockProvider);
    final List<StockItem>? loaded = items.asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('录入库存变动')),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('商品数据加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (List<StockItem> list) => list.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('暂无商品，请先在“商品”页建档。'),
                ),
              )
            : _buildForm(context, list),
      ),
      bottomNavigationBar: loaded == null || loaded.isEmpty
          ? null
          : _buildSubmitBar(loaded),
    );
  }

  Widget _buildSubmitBar(List<StockItem> items) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: 12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FilledButton(
          key: const ValueKey<String>('stock-submit-button'),
          onPressed: _submitting ? null : () => _submit(items),
          child: Text(_submitting ? '保存中…' : '保存'),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, List<StockItem> items) {
    final String? selectedProductId =
        _productId ??
        (items.length == 1 ? items.first.product.productId : null);
    _productId = selectedProductId;
    final StockItem? selectedItem = selectedProductId == null
        ? null
        : items
              .where(
                (StockItem item) => item.product.productId == selectedProductId,
              )
              .firstOrNull;
    final List<PackagingFormRecord> forms =
        selectedItem?.forms ?? const <PackagingFormRecord>[];
    if (selectedItem != null && forms.isNotEmpty) {
      final bool valid =
          _formId != null && forms.any((f) => f.formId == _formId);
      if (!valid) {
        PackagingFormRecord? leaf;
        for (final form in forms) {
          if (selectedItem.leafQtyByForm[form.formId] == 1) {
            leaf = form;
            break;
          }
        }
        _formId = leaf?.formId ?? forms.first.formId;
      }
    } else if (selectedItem == null) {
      _formId = null;
    }
    final PackagingFormRecord? selectedForm = forms
        .where((f) => f.formId == _formId)
        .firstOrNull;
    final num? qtyInput = num.tryParse(_qtyController.text.trim());
    final int? selectedLeaf = _formId == null
        ? null
        : selectedItem?.leafQtyByForm[_formId];
    final String? preview =
        (selectedForm != null && qtyInput != null && selectedLeaf != null)
        ? '折算：${formatQuantity(qtyInput)} ${selectedForm.name} = '
              '${formatQuantity(qtyInput * selectedLeaf)} '
              '${selectedItem!.product.unit.isEmpty ? '件' : selectedItem.product.unit}'
        : null;

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-product-field'),
            initialValue: selectedProductId,
            decoration: const InputDecoration(
              labelText: '商品',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择商品'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in items)
                DropdownMenuItem<String>(
                  value: item.product.productId,
                  child: Text(
                    '${item.product.name}（SKU ${item.product.sku}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择商品' : null,
            onChanged: (String? value) => setState(() {
              _productId = value;
              _formId = null;
            }),
          ),
          if (forms.length > 1) ...<Widget>[
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: const ValueKey<String>('stock-form-field'),
              initialValue: _formId,
              decoration: const InputDecoration(
                labelText: '包装形态',
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<String>>[
                for (final PackagingFormRecord form in forms)
                  DropdownMenuItem<String>(
                    value: form.formId,
                    child: Text(form.name),
                  ),
              ],
              onChanged: (String? value) => setState(() => _formId = value),
            ),
          ],
          const SizedBox(height: 16),
          Text('类型', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: <Widget>[
              for (final StockDirection direction in StockDirection.values)
                ChoiceChip(
                  key: ValueKey<String>(
                    'stock-direction-${direction.wireName}',
                  ),
                  label: Text(direction.label),
                  selected: _direction == direction,
                  onSelected: (_) => setState(() => _direction = direction),
                ),
            ],
          ),
          if (selectedItem != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '当前库存：${formatQuantity(selectedItem.quantity)}'
              '${selectedItem.product.unit.isEmpty ? '' : ' ${selectedItem.product.unit}'}',
              key: const ValueKey<String>('stock-current-quantity'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-qty-field'),
            controller: _qtyController,
            decoration: InputDecoration(
              labelText: _direction == StockDirection.stocktake
                  ? '盘点数量（实盘）'
                  : '数量',
              border: const OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: _validateQuantity,
            onChanged: (_) => setState(() {}),
          ),
          if (preview != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                preview,
                key: const ValueKey<String>('stock-conversion-preview'),
              ),
            ),
          if (_direction == StockDirection.stocktake && forms.length > 1) ...[
            const SizedBox(height: 16),
            Text(
              '多形态盘点（按各包装形态实盘数量，可多行）',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final PackagingFormRecord form in forms)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextFormField(
                  key: ValueKey<String>('stock-stocktake-qty-${form.formId}'),
                  controller: _stocktakeControllers.putIfAbsent(
                    form.formId,
                    () => TextEditingController(),
                  ),
                  decoration: InputDecoration(
                    labelText: '${form.name} 实盘数量',
                    border: const OutlineInputBorder(),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-reason-field'),
            controller: _reasonController,
            decoration: const InputDecoration(
              labelText: '原因（可选）',
              border: OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-reference-field'),
            controller: _referenceController,
            decoration: const InputDecoration(
              labelText: '单据 / 备注（可选）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-operator-field'),
            controller: _operatorController,
            decoration: const InputDecoration(
              labelText: '操作人',
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                (value ?? '').trim().isEmpty ? '请填写操作人' : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-authorizer-field'),
            controller: _authorizerController,
            decoration: InputDecoration(
              labelText: _direction == StockDirection.stocktake
                  ? '授权人（盘点必填）'
                  : '授权人（可选）',
              border: const OutlineInputBorder(),
            ),
            validator: (String? value) {
              if (_direction == StockDirection.stocktake &&
                  (value ?? '').trim().isEmpty) {
                return '盘点必须填写授权人';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-pin-field'),
            controller: _pinController,
            decoration: InputDecoration(
              labelText: _direction == StockDirection.stocktake
                  ? '管理授权码（盘点必填）'
                  : '管理授权码（仅盘点需要）',
              helperText: _direction == StockDirection.stocktake
                  ? null
                  : '入库、出库无需管理授权码',
              border: const OutlineInputBorder(),
            ),
            obscureText: true,
            validator: (String? value) {
              if (_direction != StockDirection.stocktake) {
                return null;
              }
              return (value ?? '').trim().isEmpty ? '请填写管理授权码' : null;
            },
          ),
        ],
      ),
    );
  }

  String? _validateQuantity(String? value) {
    final String text = value?.trim() ?? '';
    if (text.isEmpty) {
      if (_direction == StockDirection.stocktake &&
          _stocktakeControllers.values.any(
            (TextEditingController controller) =>
                controller.text.trim().isNotEmpty,
          )) {
        return null;
      }
      return _direction == StockDirection.stocktake ? '请输入盘点数量' : '请输入数量';
    }
    final num? qty = num.tryParse(text);
    if (qty == null) {
      return '请输入有效数量';
    }
    if (_direction == StockDirection.stocktake) {
      if (qty < 0) {
        return '盘点数量不能为负数';
      }
      return null;
    }
    if (qty <= 0) {
      return '数量必须大于 0';
    }
    return null;
  }

  Future<void> _submit(List<StockItem> items) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final String? productId = _productId;
    if (productId == null) {
      return;
    }
    setState(() => _submitting = true);
    try {
      if (_direction == StockDirection.stocktake) {
        final StockItem? item = items
            .where((StockItem it) => it.product.productId == productId)
            .firstOrNull;
        final List<StockMovementLine> entries = <StockMovementLine>[];
        if (item != null) {
          for (final PackagingFormRecord form in item.forms) {
            final String text =
                _stocktakeControllers[form.formId]?.text.trim() ?? '';
            if (text.isEmpty) {
              continue;
            }
            final num? qty = num.tryParse(text);
            if (qty == null) {
              throw ArgumentError('${form.name} 实盘数量格式不正确');
            }
            entries.add(StockMovementLine(formId: form.formId, qty: qty));
          }
        }
        if (entries.isNotEmpty) {
          await ref
              .read(stockProvider.notifier)
              .recordStocktake(
                productId: productId,
                entries: entries,
                operatorId: _operatorController.text,
                authorizedBy: _authorizerController.text,
                authorizationCode: _pinController.text,
                reason: _reasonController.text,
                reference: _referenceController.text,
              );
          if (!mounted) {
            return;
          }
          Navigator.of(context).pop();
          return;
        }
      }
      await ref
          .read(stockProvider.notifier)
          .recordMovement(
            productId: productId,
            direction: _direction,
            qty: num.parse(_qtyController.text.trim()),
            formId: _formId,
            operatorId: _operatorController.text,
            authorizedBy: _authorizerController.text,
            authorizationCode: _pinController.text,
            reason: _reasonController.text,
            reference: _referenceController.text,
          );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
  }
}
