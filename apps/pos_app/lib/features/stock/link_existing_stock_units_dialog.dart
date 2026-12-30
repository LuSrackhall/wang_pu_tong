// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../products/product_formatters.dart';
import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'data/stock_repository_provider.dart';

/// 从全店已有规格中多选未入组规格，一次绑定为同一个同款组（BR-014）。
class LinkExistingStockUnitsDialog extends ConsumerStatefulWidget {
  const LinkExistingStockUnitsDialog({
    super.key,
    required this.currentStockUnitIds,
    this.title = '关联已有规格',
  });

  /// 当前商品下的规格：不作为候选重复展示，确认时一并绑入同一组。
  final Set<String> currentStockUnitIds;
  final String title;

  @override
  ConsumerState<LinkExistingStockUnitsDialog> createState() =>
      _LinkExistingStockUnitsDialogState();
}

class _LinkExistingStockUnitsDialogState
    extends ConsumerState<LinkExistingStockUnitsDialog> {
  final Set<String> _selectedIds = <String>{};
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<StockUnitRecord>> candidates = ref.watch(
      allStockUnitsProvider,
    );
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: double.maxFinite,
        child: candidates.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(8),
            child: LinearProgressIndicator(),
          ),
          error: (Object error, StackTrace stackTrace) => Text('规格加载失败：$error'),
          data: (List<StockUnitRecord> list) {
            final List<StockUnitRecord> visible = list
                .where(
                  (StockUnitRecord unit) =>
                      !widget.currentStockUnitIds.contains(unit.stockUnitId),
                )
                .toList();
            if (visible.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(8),
                child: Text('暂无可关联的已有规格'),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    '选择未关联的其他规格，一次绑为同款规格（不改变拆箱方向）',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: <Widget>[
                        for (final StockUnitRecord unit in visible)
                          _buildCandidate(unit),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('stock-unit-group-link-confirm'),
          onPressed: _selectedIds.isEmpty || _submitting ? null : _submit,
          child: Text(_submitting ? '关联中…' : '确认关联'),
        ),
      ],
    );
  }

  Widget _buildCandidate(StockUnitRecord unit) {
    final bool alreadyGrouped = unit.groupId != null;
    final bool selected = _selectedIds.contains(unit.stockUnitId);
    return ListTile(
      key: ValueKey<String>('stock-unit-group-candidate-${unit.stockUnitId}'),
      title: Text(unit.name.isEmpty ? '未命名商品' : unit.name),
      subtitle: Text(
        '条码 ${unit.barcode} · ${unit.unit} · '
        '售价 ${formatMoney(unit.price)}',
      ),
      trailing: alreadyGrouped
          ? const Chip(label: Text('已关联'))
          : Checkbox(
              key: ValueKey<String>(
                'stock-unit-group-checkbox-${unit.stockUnitId}',
              ),
              value: selected,
              onChanged: (bool? value) => setState(() {
                if (value == true) {
                  _selectedIds.add(unit.stockUnitId);
                } else {
                  _selectedIds.remove(unit.stockUnitId);
                }
              }),
            ),
    );
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      final List<String> currentIds = widget.currentStockUnitIds.toList(
        growable: false,
      );
      final String? anchorId = currentIds.isEmpty ? null : currentIds.first;
      final StockRepository repository = await ref.read(
        stockRepositoryProvider.future,
      );
      final String? anchorGroupId = anchorId == null
          ? null
          : repository.stockItem(anchorId)?.stockUnit.groupId;
      if (anchorId != null && anchorGroupId != null) {
        for (final String selectedId in _selectedIds) {
          await ref
              .read(stockProvider.notifier)
              .joinStockUnitGroup(
                stockUnitId: anchorId,
                otherStockUnitId: selectedId,
              );
        }
      } else {
        await ref.read(stockProvider.notifier).createStockUnitGroup(<String>[
          ...currentIds,
          ..._selectedIds,
        ]);
      }
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _submitting = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('关联已有规格失败：$error')));
      }
    }
  }
}
