// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../products/application/product_catalog_controller.dart';
import '../products/product_formatters.dart';
import 'application/stock_controller.dart';
import 'application/stock_unit_pair_suggestion.dart';
import 'data/stock_repository.dart';
import 'link_existing_stock_units_dialog.dart';

const String stockUnitProductDeletedRouteResult = 'stock-unit-product-deleted';

/// 规格与拆箱搭配页：条码、单位、售价、启停与关联规格。
class StockUnitPage extends ConsumerWidget {
  const StockUnitPage({super.key, required this.stockUnitId});

  final String stockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> units = ref.watch(
      stockUnitsProvider(stockUnitId),
    );
    final List<StockUnitRecord> loadedUnits =
        units.asData?.value ?? const <StockUnitRecord>[];
    final String identity = loadedUnits.isEmpty
        ? stockUnitId
        : (loadedUnits.first.groupId ?? stockUnitId);
    final AsyncValue<List<StockUnitPairRecord>> pairs = ref.watch(
      stockUnitPairsProvider(identity),
    );
    final List<StockUnitPairRecord> loadedPairs =
        pairs.asData?.value ?? const <StockUnitPairRecord>[];

    return Scaffold(
      appBar: AppBar(title: const Text('规格')),
      body: units.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('规格加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (List<StockUnitRecord> list) {
          if (list.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('该商品规格已删除或暂无规格'),
                  const SizedBox(height: 12),
                  TextButton(
                    key: const ValueKey<String>('stock-unit-empty-back-button'),
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(
                          context,
                        ).pop(stockUnitProductDeletedRouteResult);
                      }
                    },
                    child: const Text('返回'),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: <Widget>[
              for (final StockUnitRecord unit in list)
                _StockUnitCard(
                  unit: unit,
                  pageIdentity: identity,
                  hasActivePair: loadedPairs.any(
                    (StockUnitPairRecord pair) =>
                        pair.active &&
                        (pair.sourceStockUnitId == unit.stockUnitId ||
                            pair.targetStockUnitId == unit.stockUnitId),
                  ),
                ),
              const Divider(height: 32),
              _buildGroupSection(context, ref, list),
              const Divider(height: 32),
              _buildPairSection(context, ref, identity, list, pairs),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('stock-unit-add-button'),
        onPressed: () => _openEditor(context, ref, identity: identity),
        icon: const Icon(Icons.add),
        label: const Text('添加规格'),
      ),
    );
  }

  Widget _buildGroupSection(
    BuildContext context,
    WidgetRef ref,
    List<StockUnitRecord> units,
  ) {
    final String? groupId = units.isEmpty ? null : units.first.groupId;
    final List<String> currentIds = units
        .map((StockUnitRecord unit) => unit.stockUnitId)
        .toSet()
        .toList();
    final List<StockUnitRecord> members = groupId == null
        ? const <StockUnitRecord>[]
        : ref
                  .watch(allStockUnitsProvider)
                  .value
                  ?.where(
                    (unit) =>
                        unit.groupId == groupId &&
                        !currentIds.contains(unit.stockUnitId),
                  )
                  .toList() ??
              const <StockUnitRecord>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('关联规格', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            TextButton(
              key: const ValueKey<String>('stock-unit-group-link-button'),
              onPressed: () => _openLinkDialog(context, ref, units),
              child: const Text('关联已有规格'),
            ),
          ],
        ),
        for (final StockUnitRecord member in members)
          ListTile(
            key: ValueKey<String>(
              'stock-unit-group-member-${member.stockUnitId}',
            ),
            title: Text(member.name.isEmpty ? '未命名商品' : member.name),
            subtitle: Text(
              '条码 ${member.barcode} · ${member.unit} · '
              '售价 ${formatMoney(member.price)}',
            ),
          ),
      ],
    );
  }

  Future<void> _openLinkDialog(
    BuildContext context,
    WidgetRef ref,
    List<StockUnitRecord> units,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => LinkExistingStockUnitsDialog(
        currentStockUnitIds: units
            .map((StockUnitRecord unit) => unit.stockUnitId)
            .toSet(),
      ),
    );
  }

  Widget _buildPairSection(
    BuildContext context,
    WidgetRef ref,
    String identity,
    List<StockUnitRecord> units,
    AsyncValue<List<StockUnitPairRecord>> pairs,
  ) {
    final List<StockUnitPairRecord> allPairs =
        pairs.asData?.value ?? const <StockUnitPairRecord>[];
    final Set<String> excludedPairs = allPairs
        .where((StockUnitPairRecord pair) => !pair.active)
        .map(
          (StockUnitPairRecord pair) =>
              '${pair.sourceStockUnitId}>${pair.targetStockUnitId}',
        )
        .toSet();
    final String? groupId = units.isEmpty ? null : units.first.groupId;
    final List<StockUnitPairSuggestion> suggestions = suggestStockUnitPairs(
      groupId,
      units,
      excludedPairs: excludedPairs,
    );
    final List<StockUnitPairRecord> activePairs = allPairs
        .where((StockUnitPairRecord pair) => pair.active)
        .toList();
    final List<StockUnitPairSuggestion> visibleSuggestions = suggestions
        .where(
          (StockUnitPairSuggestion suggestion) => !activePairs.any(
            (StockUnitPairRecord pair) =>
                pair.sourceStockUnitId == suggestion.sourceStockUnitId &&
                pair.targetStockUnitId == suggestion.targetStockUnitId,
          ),
        )
        .toList();
    final List<StockUnitRecord> activeUnits = units
        .where((StockUnitRecord unit) => unit.active)
        .toList(growable: false);
    final bool hasMultipleSpecs = units.length >= 2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('这箱可拆成什么', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            if (hasMultipleSpecs)
              TextButton(
                key: const ValueKey<String>('stock-unit-pair-add-button'),
                onPressed: () =>
                    _openPairEditor(context, ref, identity, activeUnits),
                child: const Text('添加拆箱搭配'),
              ),
          ],
        ),
        if (!hasMultipleSpecs)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: <Widget>[
                const Expanded(child: Text('还差一个规格，先点「添加规格」')),
                TextButton(
                  key: const ValueKey<String>(
                    'stock-unit-pair-add-spec-button',
                  ),
                  onPressed: () =>
                      _openEditor(context, ref, identity: identity),
                  child: const Text('添加规格'),
                ),
              ],
            ),
          )
        else ...<Widget>[
          for (final StockUnitPairSuggestion suggestion in visibleSuggestions)
            Card(
              key: ValueKey<String>(
                'stock-unit-pair-suggestion-${suggestion.sourceStockUnitId}-${suggestion.targetStockUnitId}',
              ),
              child: ListTile(
                title: Text(suggestion.label),
                trailing: FilledButton(
                  key: ValueKey<String>(
                    'stock-unit-pair-suggestion-confirm-${suggestion.sourceStockUnitId}-${suggestion.targetStockUnitId}',
                  ),
                  onPressed: () => _confirmSuggestion(context, ref, suggestion),
                  child: const Text('确认'),
                ),
              ),
            ),
          if (visibleSuggestions.isEmpty && suggestions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '从：${units.first.unit} 拆成：${units.last.unit}',
                key: const ValueKey<String>('stock-unit-pair-hint'),
              ),
            ),
        ],
        pairs.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object error, StackTrace stackTrace) =>
              Text('拆箱搭配加载失败：$error'),
          data: (List<StockUnitPairRecord> list) => list.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('暂无拆箱搭配'),
                )
              : Column(
                  children: <Widget>[
                    for (final StockUnitPairRecord pair in list)
                      _StockUnitPairCard(pair: pair, units: units),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _confirmSuggestion(
    BuildContext context,
    WidgetRef ref,
    StockUnitPairSuggestion suggestion,
  ) async {
    try {
      await ref
          .read(stockProvider.notifier)
          .createStockUnitPair(
            sourceStockUnitId: suggestion.sourceStockUnitId,
            targetStockUnitId: suggestion.targetStockUnitId,
          );
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _openPairEditor(
    BuildContext context,
    WidgetRef ref,
    String identity,
    List<StockUnitRecord> units,
  ) async {
    final result = await showDialog<_StockUnitPairFormResult>(
      context: context,
      builder: (_) => _StockUnitPairDialog(
        units: units,
        existingDirections:
            (ref.read(stockUnitPairsProvider(identity)).asData?.value ??
                    const <StockUnitPairRecord>[])
                .map(
                  (StockUnitPairRecord pair) =>
                      '${pair.sourceStockUnitId}>${pair.targetStockUnitId}',
                )
                .toSet(),
      ),
    );
    if (result == null) {
      return;
    }
    try {
      await ref
          .read(stockProvider.notifier)
          .createStockUnitPair(
            sourceStockUnitId: result.sourceStockUnitId,
            targetStockUnitId: result.targetStockUnitId,
          );
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    required String identity,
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
        final List<StockUnitRecord> loaded =
            ref.read(stockUnitsProvider(identity)).asData?.value ??
            const <StockUnitRecord>[];
        StockUnitRecord? anchor;
        for (final StockUnitRecord record in loaded) {
          if (record.stockUnitId == stockUnitId) {
            anchor = record;
            break;
          }
        }
        anchor ??= loaded.isEmpty ? null : loaded.first;
        final StockUnitRecord created = await ref
            .read(stockProvider.notifier)
            .createStockUnit(
              barcode: result.barcode,
              unit: result.unit,
              priceCents: result.priceCents,
              name: anchor?.name,
              category: anchor?.category,
            );
        if (anchor != null) {
          await ref
              .read(stockProvider.notifier)
              .joinStockUnitGroup(
                stockUnitId: anchor.stockUnitId,
                otherStockUnitId: created.stockUnitId,
              );
        }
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
  const _StockUnitCard({
    required this.unit,
    required this.pageIdentity,
    required this.hasActivePair,
  });

  final StockUnitRecord unit;
  final String pageIdentity;
  final bool hasActivePair;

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
              label: Text(unit.active ? '在售' : '已停用'),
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
            TextButton(
              key: ValueKey<String>('stock-unit-toggle-${unit.stockUnitId}'),
              onPressed: () => _toggleActive(context, ref),
              child: Text(unit.active ? '停用' : '启用'),
            ),
            TextButton(
              key: ValueKey<String>('stock-unit-delete-${unit.stockUnitId}'),
              onPressed: () => _confirmDelete(context, ref),
              child: const Text('删除'),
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

  Future<void> _toggleActive(BuildContext context, WidgetRef ref) async {
    final bool hadActivePair = hasActivePair;
    try {
      final controller = ref.read(stockProvider.notifier);
      if (unit.active) {
        await controller.deactivateStockUnit(unit.stockUnitId, reason: '手动停用');
        if (context.mounted && hadActivePair) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('规格已停用，关联拆箱搭配暂不可用，启用后恢复')),
          );
        }
      } else {
        await controller.activateStockUnit(unit.stockUnitId);
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('stock-unit-delete-dialog'),
        title: const Text('确认删除规格'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('条码 ${unit.barcode} · ${unit.unit}'),
            const SizedBox(height: 4),
            Text('售价 ${formatMoney(unit.price)}'),
            const SizedBox(height: 12),
            const Text('彻底删除后不可恢复，历史流水保留；删除后可用原条码重新建档。'),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('stock-unit-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await ref.read(stockProvider.notifier).deleteStockUnit(unit.stockUnitId);
    } on StockUnitDeletionException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.message,
              key: const ValueKey<String>('stock-unit-delete-error'),
            ),
          ),
        );
      }
      return;
    }
    ref.invalidate(stockProvider);
    ref.invalidate(productCatalogProvider);
    ref.invalidate(stockUnitsProvider);
    final List<StockUnitRecord> remaining = await ref.read(
      stockUnitsProvider(unit.groupId ?? pageIdentity).future,
    );
    if (!context.mounted) {
      return;
    }
    if (remaining.isEmpty) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(stockUnitProductDeletedRouteResult);
      }
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已删除规格，可用原条码重新建档')));
    }
  }
}

class _StockUnitPairCard extends ConsumerWidget {
  const _StockUnitPairCard({required this.pair, required this.units});

  final StockUnitPairRecord pair;
  final List<StockUnitRecord> units;

  String _label(String stockUnitId) {
    for (final StockUnitRecord unit in units) {
      if (unit.stockUnitId == stockUnitId) {
        return unit.unit;
      }
    }
    return stockUnitId;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      key: ValueKey<String>('stock-unit-pair-card-${pair.pairId}'),
      child: ListTile(
        title: Text(
          '${_label(pair.sourceStockUnitId)} → ${_label(pair.targetStockUnitId)}',
        ),
        subtitle: Text(pair.active ? '可拆' : '已移除'),
        trailing: pair.active
            ? TextButton(
                key: ValueKey<String>('stock-unit-pair-remove-${pair.pairId}'),
                onPressed: () => _remove(context, ref),
                child: const Text('移除'),
              )
            : TextButton(
                key: ValueKey<String>('stock-unit-pair-restore-${pair.pairId}'),
                onPressed: () => _restore(context, ref),
                child: const Text('恢复'),
              ),
      ),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    try {
      await ref
          .read(stockProvider.notifier)
          .createStockUnitPair(
            sourceStockUnitId: pair.sourceStockUnitId,
            targetStockUnitId: pair.targetStockUnitId,
            pairId: pair.pairId,
          );
    } on StockUnitPairException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('恢复失败：${error.message}')));
      }
    } on Object catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('恢复失败，请重试')));
      }
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    try {
      await ref
          .read(stockProvider.notifier)
          .removeStockUnitPair(pairId: pair.pairId, reason: '手动移除');
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('移除失败：$error')));
      }
    }
  }
}

class _StockUnitPairFormResult {
  const _StockUnitPairFormResult({
    required this.sourceStockUnitId,
    required this.targetStockUnitId,
  });

  final String sourceStockUnitId;
  final String targetStockUnitId;
}

class _StockUnitPairDialog extends StatefulWidget {
  const _StockUnitPairDialog({
    required this.units,
    required this.existingDirections,
  });

  final List<StockUnitRecord> units;
  final Set<String> existingDirections;

  @override
  State<_StockUnitPairDialog> createState() => _StockUnitPairDialogState();
}

class _StockUnitPairDialogState extends State<_StockUnitPairDialog> {
  String? _sourceStockUnitId;
  String? _targetStockUnitId;

  @override
  Widget build(BuildContext context) {
    final List<StockUnitRecord> targetUnits = _sourceStockUnitId == null
        ? const <StockUnitRecord>[]
        : widget.units
              .where(
                (StockUnitRecord unit) =>
                    unit.stockUnitId != _sourceStockUnitId &&
                    !widget.existingDirections.contains(
                      '$_sourceStockUnitId>${unit.stockUnitId}',
                    ),
              )
              .toList(growable: false);
    return AlertDialog(
      title: const Text('添加拆箱搭配'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unit-pair-source-field'),
            initialValue: _sourceStockUnitId,
            decoration: const InputDecoration(labelText: '从：'),
            items: <DropdownMenuItem<String>>[
              for (final StockUnitRecord unit in widget.units)
                DropdownMenuItem<String>(
                  value: unit.stockUnitId,
                  child: Text('${unit.barcode} · ${unit.unit}'),
                ),
            ],
            onChanged: (String? value) => setState(() {
              _sourceStockUnitId = value;
              _targetStockUnitId = null;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unit-pair-target-field'),
            initialValue: _targetStockUnitId,
            decoration: const InputDecoration(labelText: '拆成：'),
            items: <DropdownMenuItem<String>>[
              for (final StockUnitRecord unit in targetUnits)
                DropdownMenuItem<String>(
                  value: unit.stockUnitId,
                  child: Text('${unit.barcode} · ${unit.unit}'),
                ),
            ],
            onChanged: (String? value) =>
                setState(() => _targetStockUnitId = value),
          ),
          if (_sourceStockUnitId != null && targetUnits.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '该方向已有搭配记录，请使用下方卡片恢复或移除',
                key: const ValueKey<String>('stock-unit-pair-no-candidates'),
              ),
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('stock-unit-pair-save-button'),
          onPressed: () {
            final String? source = _sourceStockUnitId;
            final String? target = _targetStockUnitId;
            if (source == null || target == null) {
              return;
            }
            Navigator.of(context).pop(
              _StockUnitPairFormResult(
                sourceStockUnitId: source,
                targetStockUnitId: target,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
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
      title: Text(widget.unit == null ? '添加规格' : '编辑规格'),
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
