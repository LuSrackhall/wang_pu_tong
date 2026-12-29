// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../products/product_editor_page.dart';
import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';
import 'stock_unit_page.dart';
import 'widgets/stock_empty_action_view.dart';

/// 拆箱单录入页：从：→ 拆成：→ 实点数量 → 操作人 → 备注 → 确认。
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
  bool _targetCleanupScheduled = false;

  @override
  void initState() {
    super.initState();
    _sourceStockUnitId = widget.sourceStockUnitId;
  }

  @override
  void didUpdateWidget(StockUnpackPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceStockUnitId != widget.sourceStockUnitId) {
      _sourceStockUnitId = widget.sourceStockUnitId;
    }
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
    final AsyncValue<List<StockUnitPairRecord>> pairsAsync = ref.watch(
      allStockUnitPairsProvider,
    );
    final List<StockItem>? loaded = items.asData?.value;
    if (items.hasError) {
      final Object error = items.error!;
      return Scaffold(
        appBar: AppBar(title: const Text('拆箱单')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('规格数据加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
      );
    }
    if (pairsAsync.hasError) {
      final Object error = pairsAsync.error!;
      return Scaffold(
        appBar: AppBar(title: const Text('拆箱单')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('搭配数据加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
      );
    }
    if (loaded == null || pairsAsync.asData?.value == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('拆箱单')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final List<StockUnitPairRecord> pairs = pairsAsync.asData!.value;
    final Set<String> activeUnitIds = loaded
        .where((StockItem item) => item.stockUnit.active)
        .map((StockItem item) => item.stockUnit.stockUnitId)
        .toSet();
    final Set<String> activePairDirections = <String>{
      for (final StockUnitPairRecord pair in pairs)
        if (pair.active &&
            activeUnitIds.contains(pair.sourceStockUnitId) &&
            activeUnitIds.contains(pair.targetStockUnitId))
          '${pair.sourceStockUnitId}>${pair.targetStockUnitId}',
    };
    final List<StockItem> sourceOptions = loaded
        .where((StockItem item) => item.stockUnit.active)
        .toList(growable: false);
    final String? effectiveSourceId =
        sourceOptions.any(
          (StockItem item) => item.stockUnit.stockUnitId == _sourceStockUnitId,
        )
        ? _sourceStockUnitId
        : null;
    final List<StockItem> targetCandidates = effectiveSourceId == null
        ? const <StockItem>[]
        : loaded
              .where(
                (StockItem item) =>
                    item.stockUnit.active &&
                    item.stockUnit.stockUnitId != effectiveSourceId &&
                    activePairDirections.contains(
                      '$effectiveSourceId>${item.stockUnit.stockUnitId}',
                    ),
              )
              .toList(growable: false);
    final String? effectiveTargetId =
        effectiveSourceId != null &&
            targetCandidates.any(
              (StockItem item) =>
                  item.stockUnit.stockUnitId == _targetStockUnitId,
            )
        ? _targetStockUnitId
        : null;

    if (_targetStockUnitId != null && effectiveTargetId == null) {
      _scheduleTargetCleanup();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('拆箱单')),
      body: loaded.isEmpty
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
          : _buildForm(
              context,
              items: loaded,
              sourceOptions: sourceOptions,
              effectiveSourceId: effectiveSourceId,
              targetCandidates: targetCandidates,
              effectiveTargetId: effectiveTargetId,
              activePairDirections: activePairDirections,
            ),
      bottomNavigationBar: loaded.isEmpty
          ? null
          : _buildSubmitBar(
              items: loaded,
              sourceOptions: sourceOptions,
              effectiveSourceId: effectiveSourceId,
              targetCandidates: targetCandidates,
              effectiveTargetId: effectiveTargetId,
              activePairDirections: activePairDirections,
            ),
    );
  }

  void _scheduleTargetCleanup() {
    if (_targetCleanupScheduled) {
      return;
    }
    _targetCleanupScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _targetCleanupScheduled = false;
      if (!mounted) {
        return;
      }
      final List<StockItem>? latestItems = ref
          .read(stockProvider)
          .asData
          ?.value;
      final List<StockUnitPairRecord>? latestPairs = ref
          .read(allStockUnitPairsProvider)
          .asData
          ?.value;
      final String? target = _targetStockUnitId;
      if (latestItems == null || latestPairs == null || target == null) {
        return;
      }
      final Set<String> activeIds = latestItems
          .where((StockItem item) => item.stockUnit.active)
          .map((StockItem item) => item.stockUnit.stockUnitId)
          .toSet();
      final Set<String> directions = <String>{
        for (final StockUnitPairRecord pair in latestPairs)
          if (pair.active &&
              activeIds.contains(pair.sourceStockUnitId) &&
              activeIds.contains(pair.targetStockUnitId))
            '${pair.sourceStockUnitId}>${pair.targetStockUnitId}',
      };
      final String? source = _sourceStockUnitId;
      final bool stillValid =
          source != null &&
          activeIds.contains(source) &&
          source != target &&
          directions.contains('$source>$target');
      if (!stillValid) {
        setState(() => _targetStockUnitId = null);
      }
    });
  }

  ({String? reason, bool showPairSettingsAction}) _submitBlockReason({
    required List<StockItem> items,
    required List<StockItem> sourceOptions,
    required String? effectiveSourceId,
    required List<StockItem> targetCandidates,
    required String? effectiveTargetId,
    required Set<String> activePairDirections,
  }) {
    final StockItem? rawSourceItem = _sourceStockUnitId == null
        ? null
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == _sourceStockUnitId,
              )
              .firstOrNull;
    if (rawSourceItem != null && !rawSourceItem.stockUnit.active) {
      return (reason: '当前规格已停用，不能拆箱，请选择其他规格', showPairSettingsAction: true);
    }
    if (effectiveSourceId != null && targetCandidates.isEmpty) {
      return (
        reason: '当前规格没有可拆搭配，请到规格页「这箱可拆成什么」添加拆箱搭配',
        showPairSettingsAction: true,
      );
    }
    if (sourceOptions.isEmpty) {
      return (reason: '当前没有可拆的启用规格，请到规格页核对', showPairSettingsAction: true);
    }
    final StockItem? sourceItem = effectiveSourceId == null
        ? null
        : sourceOptions
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == effectiveSourceId,
              )
              .firstOrNull;
    if (effectiveSourceId == null || sourceItem == null) {
      return (reason: '请先选择从：的规格', showPairSettingsAction: false);
    }
    if (sourceItem.quantity < 1) {
      return (reason: '当前库存为 0，请先入库后再拆箱', showPairSettingsAction: false);
    }
    if (effectiveTargetId == null) {
      return (reason: '请先选择拆成：的规格', showPairSettingsAction: false);
    }
    if (!activePairDirections.contains(
      '$effectiveSourceId>$effectiveTargetId',
    )) {
      return (
        reason: '当前规格没有可拆搭配，请到规格页「这箱可拆成什么」添加拆箱搭配',
        showPairSettingsAction: true,
      );
    }
    final String qtyText = _actualQtyController.text.trim();
    if (qtyText.isEmpty) {
      return (reason: '请先填写实点数量', showPairSettingsAction: false);
    }
    final int? qty = int.tryParse(qtyText);
    if (qty == null) {
      return (reason: '实点数量请填写整数', showPairSettingsAction: false);
    }
    if (qty < 0) {
      return (reason: '实点数量不能为负数', showPairSettingsAction: false);
    }
    if (qty == 0 && _noteController.text.trim().isEmpty) {
      return (reason: '实点 0 时请填备注', showPairSettingsAction: false);
    }
    return (reason: null, showPairSettingsAction: false);
  }

  String? _pairSettingsProductId({
    required List<StockItem> items,
    required String? effectiveSourceId,
  }) {
    final String? widgetProduct = _sourceStockUnitId == null
        ? null
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == _sourceStockUnitId,
              )
              .firstOrNull
              ?.stockUnit
              .productId;
    if (widgetProduct != null) {
      return widgetProduct;
    }
    final String? sourceProduct = effectiveSourceId == null
        ? null
        : items
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == effectiveSourceId,
              )
              .firstOrNull
              ?.stockUnit
              .productId;
    if (sourceProduct != null) {
      return sourceProduct;
    }
    final Set<String> productIds = items
        .map((StockItem item) => item.stockUnit.productId)
        .toSet();
    if (productIds.length == 1) {
      return productIds.single;
    }
    return null;
  }

  Widget _buildSubmitBar({
    required List<StockItem> items,
    required List<StockItem> sourceOptions,
    required String? effectiveSourceId,
    required List<StockItem> targetCandidates,
    required String? effectiveTargetId,
    required Set<String> activePairDirections,
  }) {
    final ({String? reason, bool showPairSettingsAction}) block =
        _submitBlockReason(
          items: items,
          sourceOptions: sourceOptions,
          effectiveSourceId: effectiveSourceId,
          targetCandidates: targetCandidates,
          effectiveTargetId: effectiveTargetId,
          activePairDirections: activePairDirections,
        );
    final String? blockReason = block.reason;
    final String? pairSettingsProductId = block.showPairSettingsAction
        ? _pairSettingsProductId(
            items: items,
            effectiveSourceId: effectiveSourceId,
          )
        : null;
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
            if (pairSettingsProductId != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey<String>(
                    'stock-unpack-go-pair-settings-button',
                  ),
                  onPressed: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            StockUnitPage(productId: pairSettingsProductId),
                      ),
                    );
                    if (!context.mounted) {
                      return;
                    }
                    ref.invalidate(stockProvider);
                    ref.invalidate(stockUnitsProvider(pairSettingsProductId));
                    ref.invalidate(
                      stockUnitPairsProvider(pairSettingsProductId),
                    );
                    ref.invalidate(allStockUnitsProvider);
                    ref.invalidate(allStockUnitPairsProvider);
                  },
                  child: const Text('去规格页添加搭配'),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('stock-unpack-submit-button'),
                onPressed: _submitting || blockReason != null
                    ? null
                    : () => _submit(
                        items: items,
                        effectiveSourceId: effectiveSourceId,
                        targetCandidates: targetCandidates,
                        activePairDirections: activePairDirections,
                      ),
                child: Text(_submitting ? '保存中…' : '确认拆箱'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(
    BuildContext context, {
    required List<StockItem> items,
    required List<StockItem> sourceOptions,
    required String? effectiveSourceId,
    required List<StockItem> targetCandidates,
    required String? effectiveTargetId,
    required Set<String> activePairDirections,
  }) {
    final StockItem? sourceItem = effectiveSourceId == null
        ? null
        : sourceOptions
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == effectiveSourceId,
              )
              .firstOrNull;
    final StockItem? targetItem = effectiveTargetId == null
        ? null
        : targetCandidates
              .where(
                (StockItem item) =>
                    item.stockUnit.stockUnitId == effectiveTargetId,
              )
              .firstOrNull;
    final String sourceUnitLabel = sourceItem?.stockUnit.unit ?? '选择源规格';
    final String targetUnitLabel = targetItem?.stockUnit.unit ?? '选择目标规格';

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text(
            '从：$sourceUnitLabel → 拆成：$targetUnitLabel → 实点数量',
            key: const ValueKey<String>('stock-unpack-flow-hint'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey<String>('stock-unpack-source-field'),
            initialValue: effectiveSourceId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '从：',
              border: OutlineInputBorder(),
            ),
            hint: const Text('选择从：的规格'),
            items: <DropdownMenuItem<String>>[
              for (final StockItem item in sourceOptions)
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
            initialValue: effectiveTargetId,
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
              labelText: '实点数量',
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
      return '请输入实点数量';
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

  Future<void> _submit({
    required List<StockItem> items,
    required String? effectiveSourceId,
    required List<StockItem> targetCandidates,
    required Set<String> activePairDirections,
  }) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final String? sourceStockUnitId = effectiveSourceId;
    final String? targetStockUnitId = _targetStockUnitId;
    if (sourceStockUnitId == null ||
        targetStockUnitId == null ||
        !targetCandidates.any(
          (StockItem item) => item.stockUnit.stockUnitId == targetStockUnitId,
        ) ||
        !activePairDirections.contains(
          '$sourceStockUnitId>$targetStockUnitId',
        )) {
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
    } on StockUnitPairException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：${error.message}')));
    } on ArgumentError {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前搭配不可拆，请到规格页核对搭配或库存')));
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    }
  }
}
