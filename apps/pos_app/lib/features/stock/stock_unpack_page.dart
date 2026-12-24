// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_editor_page.dart';
import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';
import 'widgets/stock_empty_action_view.dart';

/// 拆箱单录入页：从：→ 拆成：→ 实点几瓶 → 操作人 → 备注 → 确认。
/// 日常拆箱只留操作人。
class StockUnpackPage extends ConsumerStatefulWidget {
  const StockUnpackPage({super.key, this.sourceStockUnitId});

  final String? sourceStockUnitId;

  @override
  ConsumerState<StockUnpackPage> createState() => _StockUnpackPageState();
}

class _StockUnpackPageState extends ConsumerState<StockUnpackPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _actualQtyController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  String? _sourceStockUnitId;
  String? _targetStockUnitId;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _sourceStockUnitId = widget.sourceStockUnitId;
  }

  @override
  void dispose() {
    _actualQtyController.dispose();
    _noteController.dispose();
    _operatorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<StockItem>> items = ref.watch(stockProvider);
    final List<StockItem>? loaded = items.asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('拆箱单')),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('商品数据加载失败：$error', textAlign: TextAlign.center),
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
    final String? blockReason = _submitBlockReason(items);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: 12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (blockReason != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  blockReason,
                  key: const ValueKey<String>('stock-unpack-submit-hint'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('stock-unpack-submit-button'),
                onPressed: _submitting || blockReason != null
                    ? null
                    : () => _submit(items),
                child: Text(_submitting ? '保存中…' : '确认拆箱'),
              ),
            ),
          ],
        ),
      ),
    );
  }

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_editor_page.dart';
import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';
import 'widgets/stock_empty_action_view.dart';

/// 拆箱单录入页：从：→ 拆成：→ 实点几瓶 → 操作人 → 备注 → 确认。
/// 日常拆箱只留操作人。
class StockUnpackPage extends ConsumerStatefulWidget {
  const StockUnpackPage({super.key, this.sourceStockUnitId});

  final String? sourceStockUnitId;

  @override
  ConsumerState<StockUnpackPage> createState() => _StockUnpackPageState();
}

class _StockUnpackPageState extends ConsumerState<StockUnpackPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _actualQtyController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  String? _sourceStockUnitId;
  String? _targetStockUnitId;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _sourceStockUnitId = widget.sourceStockUnitId;
  }

  @override
  void dispose() {
    _actualQtyController.dispose();
    _noteController.dispose();
    _operatorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<StockItem>> items = ref.watch(stockProvider);
    final List<StockItem>? loaded = items.asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('拆箱单')),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('规格数据加载失败：$error', textAlign: TextAlign.center),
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
    final String? blockReason = _submitBlockReason(items);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: 12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (blockReason != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  blockReason,
                  key: const ValueKey<String>('stock-unpack-submit-hint'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('stock-unpack-submit-button'),
                onPressed: _submitting || blockReason != null
                    ? null
                    : () => _submit(items),
                child: Text(_submitting ? '保存中…' : '确认拆箱'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  StockItem? _sourceItemFor(List<StockItem> items) {
    final String? sourceId = _sourceStockUnitId;
    if (sourceId == null) {
      return null;
    }
    for (final StockItem item in items) {
      if (item.stockUnit.stockUnitId == sourceId) {
        return item;
      }
    }
    return null;
  }

  String? _submitBlockReason(List<StockItem> items) {
    final StockItem? sourceItem = _sourceItemFor(items);
    if (sourceItem == null) {
      return '请先选择从：的规格';
    }
    if (sourceItem.quantity < 1) {
      return '当前库存为 0，请先入库后再拆箱';
    }
    if (_targetStockUnitId == null) {
      return '请先选择拆成：的规格';
    }
    final String qtyText = _actualQtyController.text.trim();
    if (qtyText.isEmpty) {
      return '请先填写实点几瓶';
    }
    final int? qty = int.tryParse(qtyText);
    if (qty == null) {
      return '实点几瓶请填写整数';
    }
    if (qty < 0) {
      return '实点数量不能为负数';
    }
    if (qty == 0 && _noteController.text.trim().isEmpty) {
      return '实点 0 时请填备注';
    }
    return null;
  }

  Widget _buildForm(BuildContext context, List<StockItem> items) {
    final String? sourceId = _sourceStockUnitId;
    final StockItem? sourceItem = sourceId == null
        ? null
        : items
              .where((StockItem item) => item.stockUnit.stockUnitId == sourceId)
              .firstOrNull;
    final List<StockItem> targetCandidates = sourceItem == null
        ? items
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.productId ==
                        sourceItem.stockUnit.productId &&
                    item.stockUnit.stockUnitId !=
                        sourceItem.stockUnit.stockUnitId,
              )
              .toList(growable: false);

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Text(
            '从：整箱 → 拆成：单瓶 → 实点几瓶',
            key: ValueKey<String>('stock-unpack-flow-hint'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unpack-source-field'),
            initialValue: sourceId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '从：',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择从：的规格'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in items)
                DropdownMenuItem<String>(
                  value: item.stockUnit.stockUnitId,
                  child: Text(
                    '${item.stockUnit.unit}（条码 ${item.stockUnit.barcode}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择从：的规格' : null,
            onChanged: (String? value) => setState(() {
              _sourceStockUnitId = value;
              _targetStockUnitId = null;
            }),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unpack-target-field'),
            initialValue: _targetStockUnitId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '拆成：',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择拆成：的规格'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in targetCandidates)
                DropdownMenuItem<String>(
                  value: item.stockUnit.stockUnitId,
                  child: Text(
                    '${item.stockUnit.unit}（条码 ${item.stockUnit.barcode}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择拆成：的规格' : null,
            onChanged: (String? value) =>
                setState(() => _targetStockUnitId = value),
          ),
          if (sourceItem != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '当前库存：${formatQuantity(sourceItem.quantity)}'
              '${sourceItem.stockUnit.unit.isEmpty ? '' : ' ${sourceItem.stockUnit.unit}'}',
              key: const ValueKey<String>('stock-unpack-current-quantity'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-actual-qty-field'),
            controller: _actualQtyController,
            decoration: const InputDecoration(
              labelText: '实点几瓶',
              helperText: '拆后目标单位实盘数量',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            validator: _validateActualQty,
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-note-field'),
            controller: _noteController,
            decoration: const InputDecoration(
              labelText: '备注',
              helperText: '实点 0 时请填备注',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-operator-field'),
            controller: _operatorController,
            decoration: const InputDecoration(
              labelText: '操作人',
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                (value ?? '').trim().isEmpty ? '请填写操作人' : null,
          ),
        ],
      ),
    );
  }

  String? _validateActualQty(String? value) {
    final String text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入实点几瓶';
    }
    final int? qty = int.tryParse(text);
    if (qty == null) {
      return '请输入整数';
    }
    if (qty < 0) {
      return '实点数量不能为负数';
    }
    if (qty == 0 && _noteController.text.trim().isEmpty) {
      return '实点 0 时请填备注';
    }
    return null;
  }

  Future<void> _submit(List<StockItem> items) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final String? sourceStockUnitId = _sourceStockUnitId;
    final String? targetStockUnitId = _targetStockUnitId;
    if (sourceStockUnitId == null || targetStockUnitId == null) {
      return;
    }
    setState(() => _submitting = true);
    try {
      await ref
          .read(stockProvider.notifier)
          .recordStockUnpack(
            sourceStockUnitId: sourceStockUnitId,
            targetStockUnitId: targetStockUnitId,
            actualQty: int.parse(_actualQtyController.text.trim()),
            operatorId: _operatorController.text,
            note: _noteController.text,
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
  Widget _buildForm(BuildContext context, List<StockItem> items) {
    final String? sourceId = _sourceStockUnitId;
    final StockItem? sourceItem = sourceId == null
        ? null
        : items
              .where((StockItem item) => item.stockUnit.stockUnitId == sourceId)
              .firstOrNull;
    final List<StockItem> targetCandidates = sourceItem == null
        ? items
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.productId ==
                        sourceItem.stockUnit.productId &&
                    item.stockUnit.stockUnitId !=
                        sourceItem.stockUnit.stockUnitId,
              )
              .toList(growable: false);

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Text(
            '从：整箱 → 拆成：单瓶 → 实点几瓶',
            key: ValueKey<String>('stock-unpack-flow-hint'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unpack-source-field'),
            initialValue: sourceId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '从：',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择从：的商品'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in items)
                DropdownMenuItem<String>(
                  value: item.stockUnit.stockUnitId,
                  child: Text(
                    '${item.stockUnit.unit}（条码 ${item.stockUnit.barcode}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择从：的商品' : null,
            onChanged: (String? value) => setState(() {
              _sourceStockUnitId = value;
              _targetStockUnitId = null;
            }),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unpack-target-field'),
            initialValue: _targetStockUnitId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '拆成：',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择拆成：的商品'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in targetCandidates)
                DropdownMenuItem<String>(
                  value: item.stockUnit.stockUnitId,
                  child: Text(
                    '${item.stockUnit.unit}（条码 ${item.stockUnit.barcode}）',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            validator: (String? value) => value == null ? '请选择拆成：的商品' : null,
            onChanged: (String? value) =>
                setState(() => _targetStockUnitId = value),
          ),
          if (sourceItem != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '当前库存：${formatQuantity(sourceItem.quantity)}'
              '${sourceItem.stockUnit.unit.isEmpty ? '' : ' ${sourceItem.stockUnit.unit}'}',
              key: const ValueKey<String>('stock-unpack-current-quantity'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-actual-qty-field'),
            controller: _actualQtyController,
            decoration: const InputDecoration(
              labelText: '实点几瓶',
              helperText: '拆后目标单位实盘数量',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            validator: _validateActualQty,
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-note-field'),
            controller: _noteController,
            decoration: const InputDecoration(
              labelText: '备注',
              helperText: '实点 0 时请填备注',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey<String>('stock-unpack-operator-field'),
            controller: _operatorController,
            decoration: const InputDecoration(
              labelText: '操作人',
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                (value ?? '').trim().isEmpty ? '请填写操作人' : null,
          ),
        ],
      ),
    );
  }

  String? _validateActualQty(String? value) {
    final String text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入实点几瓶';
    }
    final int? qty = int.tryParse(text);
    if (qty == null) {
      return '请输入整数';
    }
    if (qty < 0) {
      return '实点数量不能为负数';
    }
    if (qty == 0 && _noteController.text.trim().isEmpty) {
      return '实点 0 时请填备注';
    }
    return null;
  }

  Future<void> _submit(List<StockItem> items) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final String? sourceStockUnitId = _sourceStockUnitId;
    final String? targetStockUnitId = _targetStockUnitId;
    if (sourceStockUnitId == null || targetStockUnitId == null) {
      return;
    }
    setState(() => _submitting = true);
    try {
      await ref
          .read(stockProvider.notifier)
          .recordStockUnpack(
            sourceStockUnitId: sourceStockUnitId,
            targetStockUnitId: targetStockUnitId,
            actualQty: int.parse(_actualQtyController.text.trim()),
            operatorId: _operatorController.text,
            note: _noteController.text,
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
