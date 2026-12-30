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

/// 可售商品详情页：资料、启停、改价与价格历史。
class ProductDetailPage extends ConsumerWidget {
  const ProductDetailPage({super.key, required this.stockUnitId});

  final String stockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ProductDetail?> detail = ref.watch(
      productDetailProvider(stockUnitId),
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
            : _ProductDetailBody(detail: value, stockUnitId: stockUnitId),
      ),
    );
  }
}

class _ProductDetailBody extends ConsumerWidget {
  const _ProductDetailBody({required this.detail, required this.stockUnitId});

  final ProductDetail detail;
  final String stockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final StockUnitRecord product = detail.product;
    final String memberKey = product.groupId ?? stockUnitId;
    final List<StockUnitRecord> stockUnits =
        ref.watch(stockUnitsProvider(memberKey)).value ??
        const <StockUnitRecord>[];
    StockUnitRecord? currentUnit;
    for (final StockUnitRecord unit in stockUnits) {
      if (unit.stockUnitId == stockUnitId) {
        currentUnit = unit;
        break;
      }
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  product.name.isEmpty ? '未命名商品' : product.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                _InfoRow(
                  label: '分类',
                  value: product.category.isEmpty ? '未分类' : product.category,
                ),
                if (currentUnit != null)
                  _InfoRow(
                    label: '当前售价',
                    value: formatMoney(currentUnit.price),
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
              onPressed: () => _changePrice(context, ref, currentUnit),
              icon: const Icon(Icons.price_change_outlined),
              label: const Text('改价'),
            ),
            OutlinedButton.icon(
              key: const ValueKey<String>('product-edit'),
              onPressed: () => _editProduct(context, ref, currentUnit),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑资料'),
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
              onPressed: () async {
                final Object? result = await Navigator.of(context)
                    .push<Object?>(
                      MaterialPageRoute<Object?>(
                        builder: (_) => StockUnitPage(stockUnitId: stockUnitId),
                      ),
                    );
                if (!context.mounted) {
                  return;
                }
                ref.invalidate(productCatalogProvider);
                if (result == stockUnitProductDeletedRouteResult &&
                    Navigator.of(context).canPop()) {
                  Navigator.of(context).pop(stockUnitProductDeletedRouteResult);
                }
              },
              child: const Text('管理规格'),
            ),
          ],
        ),
        _StockUnitSummary(
          groupIdOrStockUnitId: memberKey,
          currentStockUnitId: stockUnitId,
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

  Future<void> _changePrice(
    BuildContext context,
    WidgetRef ref,
    StockUnitRecord? currentUnit,
  ) async {
    if (currentUnit == null || !currentUnit.active) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('该商品暂无可用规格，无法改价')));
      }
      return;
    }
    final request = await showPriceChangeDialog(
      context,
      stockUnit: currentUnit,
    );
    if (request == null) {
      return;
    }
    try {
      final repository = await ref.read(stockRepositoryProvider.future);
      repository.updateStockUnit(
        stockUnitId: currentUnit.stockUnitId,
        priceCents: request.newPrice.cents,
        operatorId: request.operatorId,
      );
      ref.invalidate(stockProvider);
      ref.invalidate(productCatalogProvider);
      ref.invalidate(
        stockUnitsProvider(currentUnit.groupId ?? currentUnit.stockUnitId),
      );
      ref.invalidate(productDetailProvider(currentUnit.stockUnitId));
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
    final Object? result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(
        builder: (_) => ProductEditorPage(stockUnit: stockUnit),
      ),
    );
    ref.invalidate(productCatalogProvider);
    ref.invalidate(stockProvider);
    ref.invalidate(
      stockUnitsProvider(detail.product.groupId ?? detail.product.stockUnitId),
    );
    ref.invalidate(productDetailProvider(detail.product.stockUnitId));
    if (result == stockUnitProductDeletedRouteResult &&
        context.mounted &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop(stockUnitProductDeletedRouteResult);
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
    required this.groupIdOrStockUnitId,
    required this.currentStockUnitId,
  });

  final String groupIdOrStockUnitId;
  final String currentStockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> units = ref.watch(
      stockUnitsProvider(groupIdOrStockUnitId),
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
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (unit.stockUnitId == currentStockUnitId)
                            Chip(
                              key: const ValueKey<String>(
                                'product-stock-unit-current',
                              ),
                              label: const Text('当前'),
                              backgroundColor: colors.primaryContainer,
                            ),
                          Text(unit.active ? '在售' : '已停用'),
                          TextButton(
                            key: ValueKey<String>(
                              'product-stock-unit-toggle-${unit.stockUnitId}',
                            ),
                            onPressed: () => _toggleActive(context, ref, unit),
                            child: Text(unit.active ? '停用' : '启用'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Future<void> _toggleActive(
    BuildContext context,
    WidgetRef ref,
    StockUnitRecord unit,
  ) async {
    final bool nextActive = !unit.active;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(nextActive ? '启用规格' : '停用规格'),
        content: Text(
          nextActive
              ? '启用后该规格会重新出现在收银选择中，是否继续？'
              : '停用后该规格不可在收银中选择，历史数据会完整保留，是否继续？',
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
      final controller = ref.read(stockProvider.notifier);
      if (nextActive) {
        await controller.activateStockUnit(unit.stockUnitId);
      } else {
        await controller.deactivateStockUnit(unit.stockUnitId, reason: '手动停用');
      }
      ref.invalidate(productCatalogProvider);
      ref.invalidate(productDetailProvider(currentStockUnitId));
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }
}
