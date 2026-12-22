// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_editor_page.dart';
import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';
import 'widgets/stock_empty_action_view.dart';

/// 库存变动录入页：入库、出库或盘点。
class StockMovementPage extends ConsumerStatefulWidget {
  const StockMovementPage({super.key, this.stockUnitId, this.initialDirection});

  final String? stockUnitId;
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
  String? _stockUnitId;
  late StockDirection _direction;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _stockUnitId = widget.stockUnitId;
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
            child: Text('库存单位数据加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (List<StockItem> list) => list.isEmpty
            ? StockEmptyActionView(
                title: '还没有商品',
                message: '先新建一个商品，再回来入库或盘点。',
                actions: <StockEmptyAction>[
                  StockEmptyAction(
                    label: '新建商品',
                    key: const ValueKey<String>(
                      'stock-empty-create-product-button',
                    ),
                    onPressed: () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => const ProductEditorPage(),
                        ),
                      );
                      ref.invalidate(stockProvider);
                    },
                  ),
                ],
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
    final String? selectedStockUnitId =
        _stockUnitId ??
        (items.length == 1 ? items.first.stockUnit.stockUnitId : null);
    _stockUnitId = selectedStockUnitId;
    final StockItem? selectedItem = selectedStockUnitId == null
        ? null
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == selectedStockUnitId,
              )
              .firstOrNull;

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-product-field'),
            initialValue: selectedStockUnitId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '库存单位',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择库存单位'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in items)
                DropdownMenuItem<String>(
                  value: item.stockUnit.stockUnitId,
                  child: Text(
                    '${item.product.name}（条码 ${item.stockUnit.barcode} · ${item.stockUnit.unit}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择库存单位' : null,
            onChanged: (String? value) => setState(() => _stockUnitId = value),
          ),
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
              '${selectedItem.stockUnit.unit.isEmpty ? '' : ' ${selectedItem.stockUnit.unit}'}',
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
          ),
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
    final String? stockUnitId = _stockUnitId;
    if (stockUnitId == null) {
      return;
    }
    setState(() => _submitting = true);
    try {
      await ref
          .read(stockProvider.notifier)
          .recordMovement(
            stockUnitId: stockUnitId,
            direction: _direction,
            qty: num.parse(_qtyController.text.trim()),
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
