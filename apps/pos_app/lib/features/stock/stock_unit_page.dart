// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../products/product_formatters.dart';
import 'application/stock_controller.dart';

/// 商品库存单位列表页：条码、单位、售价、启停。
class StockUnitPage extends ConsumerWidget {
  const StockUnitPage({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> units = ref.watch(
      stockUnitsProvider(productId),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('库存单位')),
      body: units.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('库存单位加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (List<StockUnitRecord> list) => list.isEmpty
            ? const Center(child: Text('暂无库存单位'))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: <Widget>[
                  for (final StockUnitRecord unit in list)
                    _StockUnitCard(unit: unit),
                ],
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('stock-unit-add-button'),
        onPressed: () => _openEditor(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('新增库存单位'),
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    StockUnitRecord? unit,
  }) async {
    final result = await showDialog<_StockUnitFormResult>(
      context: context,
      builder: (_) => _StockUnitDialog(unit: unit),
    );
    if (result == null) {
      return;
    }
    try {
      if (unit == null) {
        await ref
            .read(stockProvider.notifier)
            .createStockUnit(
              productId: productId,
              barcode: result.barcode,
              unit: result.unit,
              priceCents: result.priceCents,
            );
      } else {
        await ref
            .read(stockProvider.notifier)
            .updateStockUnit(
              stockUnitId: unit.stockUnitId,
              barcode: result.barcode,
              unit: result.unit,
              priceCents: result.priceCents,
            );
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }
}

class _StockUnitCard extends ConsumerWidget {
  const _StockUnitCard({required this.unit});

  final StockUnitRecord unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey<String>('stock-unit-card-${unit.stockUnitId}'),
      child: ListTile(
        title: Text('条码 ${unit.barcode} · ${unit.unit}'),
        subtitle: Text('售价 ${formatMoney(unit.price)}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Chip(
              label: Text(unit.active ? '启用' : '已停用'),
              backgroundColor: unit.active
                  ? colors.secondaryContainer
                  : colors.errorContainer,
            ),
            IconButton(
              key: ValueKey<String>('stock-unit-edit-${unit.stockUnitId}'),
              tooltip: '编辑',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _edit(context, ref),
            ),
            if (unit.active)
              TextButton(
                key: ValueKey<String>(
                  'stock-unit-deactivate-${unit.stockUnitId}',
                ),
                onPressed: () => _deactivate(context, ref),
                child: const Text('停用'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<_StockUnitFormResult>(
      context: context,
      builder: (_) => _StockUnitDialog(unit: unit),
    );
    if (result == null) {
      return;
    }
    try {
      await ref
          .read(stockProvider.notifier)
          .updateStockUnit(
            stockUnitId: unit.stockUnitId,
            barcode: result.barcode,
            unit: result.unit,
            priceCents: result.priceCents,
          );
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _deactivate(BuildContext context, WidgetRef ref) async {
    try {
      await ref
          .read(stockProvider.notifier)
          .deactivateStockUnit(unit.stockUnitId, reason: '手动停用');
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('停用失败：$error')));
      }
    }
  }
}

class _StockUnitFormResult {
  const _StockUnitFormResult({
    required this.barcode,
    required this.unit,
    required this.priceCents,
  });

  final String barcode;
  final String unit;
  final int priceCents;
}

class _StockUnitDialog extends StatefulWidget {
  const _StockUnitDialog({this.unit});

  final StockUnitRecord? unit;

  @override
  State<_StockUnitDialog> createState() => _StockUnitDialogState();
}

class _StockUnitDialogState extends State<_StockUnitDialog> {
  late final TextEditingController _barcodeController;
  late final TextEditingController _unitController;
  late final TextEditingController _priceController;

  @override
  void initState() {
    super.initState();
    final unit = widget.unit;
    _barcodeController = TextEditingController(text: unit?.barcode ?? '');
    _unitController = TextEditingController(text: unit?.unit ?? '');
    _priceController = TextEditingController(
      text: unit == null ? '' : (unit.priceCents / 100).toString(),
    );
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.unit == null ? '新增库存单位' : '编辑库存单位'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('stock-unit-barcode-field'),
            controller: _barcodeController,
            decoration: const InputDecoration(labelText: '条码'),
          ),
          TextField(
            key: const ValueKey<String>('stock-unit-unit-field'),
            controller: _unitController,
            decoration: const InputDecoration(labelText: '单位'),
          ),
          TextField(
            key: const ValueKey<String>('stock-unit-price-field'),
            controller: _priceController,
            decoration: const InputDecoration(labelText: '售价（元）'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('stock-unit-save-button'),
          onPressed: () {
            final price = double.tryParse(_priceController.text.trim());
            if (price == null) {
              return;
            }
            Navigator.of(context).pop(
              _StockUnitFormResult(
                barcode: _barcodeController.text.trim(),
                unit: _unitController.text.trim(),
                priceCents: (price * 100).round(),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
