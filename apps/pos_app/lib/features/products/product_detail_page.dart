// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../stock/application/stock_controller.dart';
import '../stock/data/stock_repository_provider.dart';
import '../stock/stock_unit_page.dart';
import 'application/product_catalog_controller.dart';
import 'data/product_repository.dart';
import 'product_editor_page.dart';
import 'product_formatters.dart';
import 'widgets/price_change_dialog.dart';

/// 商品详情页：资料、启停、改价与价格历史。
class ProductDetailPage extends ConsumerWidget {
  const ProductDetailPage({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ProductDetail?> detail = ref.watch(
      productDetailProvider(productId),
    );

    return Scaffold(
      appBar: AppBar(title: Text(detail.value?.product.name ?? '商品详情')),
      body: detail.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('商品详情加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (ProductDetail? value) => value == null
            ? const Center(child: Text('商品不存在或已被移除'))
            : _ProductDetailBody(detail: value),
      ),
    );
  }
}

class _ProductDetailBody extends ConsumerWidget {
  const _ProductDetailBody({required this.detail});

  final ProductDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ProductRecord product = detail.product;
    final List<StockUnitRecord> stockUnits =
        ref.watch(stockUnitsProvider(product.productId)).value ??
        const <StockUnitRecord>[];
    final StockUnitRecord? primaryUnit = stockUnits.isEmpty
        ? null
        : stockUnits.first;
    final bool hasActiveUnit = stockUnits.any(
      (StockUnitRecord unit) => unit.active,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        product.name.isEmpty ? '未命名商品' : product.name,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    Chip(
                      key: const ValueKey<String>('product-status-chip'),
                      label: Text(hasActiveUnit ? '在售' : '已停用'),
                      backgroundColor: hasActiveUnit
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : Theme.of(context).colorScheme.errorContainer,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _InfoRow(
                  label: '分类',
                  value: product.category.isEmpty ? '未分类' : product.category,
                ),
                if (primaryUnit != null)
                  _InfoRow(
                    label: '当前售价',
                    value: formatMoney(primaryUnit.price),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: <Widget>[
            FilledButton.icon(
              key: const ValueKey<String>('product-change-price'),
              onPressed: () => _changePrice(context, ref),
              icon: const Icon(Icons.price_change_outlined),
              label: const Text('改价'),
            ),
            OutlinedButton.icon(
              key: const ValueKey<String>('product-edit'),
              onPressed: () => _editProduct(
                context,
                ref,
                stockUnits.isEmpty ? null : stockUnits.first,
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑资料'),
            ),
            OutlinedButton.icon(
              key: const ValueKey<String>('product-toggle-active'),
              onPressed: () => _toggleActive(context, ref),
              icon: Icon(
                hasActiveUnit
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              label: Text(hasActiveUnit ? '停用商品' : '启用商品'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          children: <Widget>[
            Expanded(
              child: Text('规格', style: Theme.of(context).textTheme.titleLarge),
            ),
            TextButton(
              key: const ValueKey<String>('product-stock-units-manage'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => StockUnitPage(productId: product.productId),
                ),
              ),
              child: const Text('管理规格'),
            ),
          ],
        ),
        _StockUnitSummary(
          productId: product.productId,
          currentStockUnitId: primaryUnit?.stockUnitId,
        ),
        const SizedBox(height: 24),
        Text('价格历史', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          '修改售价会保留旧价、新价、操作人与时间；收银台上的「本单优惠价」只作用于本单，不进入价格历史。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (detail.priceHistory.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.history),
              title: Text('暂无改价记录'),
            ),
          )
        else
          for (final change in detail.priceHistory.reversed)
            Card(
              key: ValueKey<String>('price-history-${change.eventId}'),
              child: ListTile(
                leading: const Icon(Icons.history),
                title: Text(
                  '${formatMoney(change.oldPrice)} → ${formatMoney(change.newPrice)}',
                ),
                subtitle: Text(
                  '${formatDateTime(change.occurredAt)} · '
                  '操作人：${change.operatorId}',
                ),
              ),
            ),
      ],
    );
  }

  Future<void> _changePrice(BuildContext context, WidgetRef ref) async {
    final List<StockUnitRecord> units = await ref.read(
      stockUnitsProvider(detail.product.productId).future,
    );
    if (!context.mounted) {
      return;
    }
    StockUnitRecord? target;
    for (final StockUnitRecord unit in units) {
      if (unit.active) {
        target = unit;
        break;
      }
    }
    if (target == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('该商品暂无可用规格，无法改价')));
      }
      return;
    }
    final request = await showPriceChangeDialog(context, stockUnit: target);
    if (request == null) {
      return;
    }
    try {
      final repository = await ref.read(stockRepositoryProvider.future);
      repository.updateStockUnit(
        stockUnitId: target.stockUnitId,
        priceCents: request.newPrice.cents,
        operatorId: request.operatorId,
      );
      ref.invalidate(stockProvider);
      ref.invalidate(productCatalogProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('改价成功')));
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('改价失败：$error')));
      }
    }
  }

  Future<void> _editProduct(
    BuildContext context,
    WidgetRef ref,
    StockUnitRecord? stockUnit,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductEditorPage(stockUnit: stockUnit),
      ),
    );
    ref.invalidate(productCatalogProvider);
    ref.invalidate(stockProvider);
  }

  Future<void> _toggleActive(BuildContext context, WidgetRef ref) async {
    final bool nextActive =
        !(ref
                .watch(stockUnitsProvider(detail.product.productId))
                .value
                ?.any((StockUnitRecord unit) => unit.active) ??
            detail.product.active);
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(nextActive ? '启用商品' : '停用商品'),
        content: Text(
          nextActive
              ? '启用后该商品会重新出现在收银选择中，是否继续？'
              : '停用后该商品不可在收银中选择，历史数据会完整保留，是否继续？',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('product-toggle-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(nextActive ? '确认启用' : '确认停用'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .setActive(detail.product.productId, nextActive);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ],
      ),
    );
  }
}

class _StockUnitSummary extends ConsumerWidget {
  const _StockUnitSummary({
    required this.productId,
    required this.currentStockUnitId,
  });

  final String productId;
  final String? currentStockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> units = ref.watch(
      stockUnitsProvider(productId),
    );
    final ColorScheme colors = Theme.of(context).colorScheme;
    return units.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(8),
        child: LinearProgressIndicator(),
      ),
      error: (Object error, StackTrace stackTrace) => Text('规格加载失败：$error'),
      data: (List<StockUnitRecord> list) => list.isEmpty
          ? const Padding(padding: EdgeInsets.all(8), child: Text('暂无规格'))
          : Column(
              children: <Widget>[
                for (final StockUnitRecord unit in list)
                  Card(
                    key: ValueKey<String>(
                      'product-stock-unit-${unit.stockUnitId}',
                    ),
                    child: ListTile(
                      title: Text('条码 ${unit.barcode} · ${unit.unit}'),
                      subtitle: Text('售价 ${formatMoney(unit.price)}'),
                      trailing: unit.stockUnitId == currentStockUnitId
                          ? Chip(
                              key: const ValueKey<String>(
                                'product-stock-unit-current',
                              ),
                              label: const Text('当前'),
                              backgroundColor: colors.primaryContainer,
                            )
                          : Chip(label: Text(unit.active ? '启用' : '已停用')),
                    ),
                  ),
              ],
            ),
    );
  }
}
