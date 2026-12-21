// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'stock_formatters.dart';
import 'stock_movement_page.dart';

/// 商品库存详情页：当前投影库存、负库存提示与完整库存流水。
class StockDetailPage extends ConsumerWidget {
  const StockDetailPage({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<StockItem?> item = ref.watch(stockItemProvider(productId));
    final AsyncValue<List<StockMovementRecord>> movements = ref.watch(
      stockMovementsProvider(productId),
    );

    return Scaffold(
      appBar: AppBar(title: Text(item.value?.product.name ?? '库存详情')),
      body: item.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('库存详情加载失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (StockItem? value) => value == null
            ? const Center(child: Text('商品不存在或已被移除'))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: <Widget>[
                  _StockSummaryCard(item: value),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton.icon(
                        key: const ValueKey<String>('stock-in-button'),
                        onPressed: () =>
                            _openMovement(context, StockDirection.inbound),
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('入库'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey<String>('stock-out-button'),
                        onPressed: () =>
                            _openMovement(context, StockDirection.outbound),
                        icon: const Icon(
                          Icons.indeterminate_check_box_outlined,
                        ),
                        label: const Text('出库'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey<String>('stock-adjust-button'),
                        onPressed: () =>
                            _openMovement(context, StockDirection.stocktake),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('盘点'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text('库存流水', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  movements.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (Object error, StackTrace stackTrace) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('库存流水加载失败：$error'),
                    ),
                    data: (List<StockMovementRecord> records) => records.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('暂无库存流水'),
                          )
                        : Column(
                            children: <Widget>[
                              for (final StockMovementRecord record
                                  in records.reversed)
                                _StockMovementCard(
                                  record: record,
                                  leafName: value.product.unit,
                                ),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _openMovement(
    BuildContext context,
    StockDirection direction,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StockMovementPage(
          productId: productId,
          initialDirection: direction,
        ),
      ),
    );
  }
}

class _StockSummaryCard extends StatelessWidget {
  const _StockSummaryCard({required this.item});

  final StockItem item;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final ProductRecord product = item.product;
    final bool negative = item.isNegative;
    return Card(
      color: negative ? colors.errorContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              product.name.isEmpty ? '未命名商品' : product.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              'SKU ${product.sku}'
              '${product.category.isEmpty ? '' : ' · ${product.category}'}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text('当前库存：', style: Theme.of(context).textTheme.titleMedium),
                Text(
                  '${formatQuantity(item.quantity)}'
                  '${product.unit.isEmpty ? '' : ' ${product.unit}'}',
                  key: const ValueKey<String>('stock-detail-quantity'),
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: negative ? colors.error : null,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (item.breakdown.length > 1 &&
                formatPackagingBreakdown(
                  item.breakdown,
                ).isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                formatPackagingBreakdown(item.breakdown),
                key: const ValueKey<String>('stock-detail-breakdown'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if (negative) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Icon(Icons.warning_amber_rounded, color: colors.error),
                  const SizedBox(width: 6),
                  Text(
                    '负库存：库存已低于 0，请核对出入库流水',
                    key: const ValueKey<String>('stock-detail-negative'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.error,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StockMovementCard extends StatelessWidget {
  const _StockMovementCard({required this.record, required this.leafName});

  final StockMovementRecord record;
  final String leafName;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool isStocktake = record.direction == 'adjust';
    final IconData icon = switch (record.direction) {
      'in' => Icons.add_box_outlined,
      'out' => Icons.indeterminate_check_box_outlined,
      _ => Icons.fact_check_outlined,
    };
    return Card(
      key: ValueKey<String>('stock-movement-${record.eventId}'),
      child: ListTile(
        leading: Icon(
          icon,
          color: record.delta < 0 ? colors.error : colors.primary,
        ),
        title: Row(
          children: <Widget>[
            Text(stockDirectionLabel(record.direction)),
            const SizedBox(width: 8),
            Text(
              formatSignedQuantity(record.delta),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: record.delta < 0 ? colors.error : null,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (record.formNameSnapshot != null && record.leafQty != null)
              Text(
                '原录入：${formatQuantity(record.qty)} ${record.formNameSnapshot}'
                ' / ${formatQuantity(record.leafQty!)} $leafName',
                key: ValueKey<String>('stock-movement-input-${record.eventId}'),
              ),
            if (isStocktake) Text('盘点数量：${formatQuantity(record.qty)}'),
            if (record.reason.isNotEmpty) Text('原因：${record.reason}'),
            if (record.reference.isNotEmpty) Text('单据：${record.reference}'),
            Text(formatStockDateTime(record.occurredAt)),
          ],
        ),
        trailing: isStocktake ? const Chip(label: Text('盘点')) : null,
      ),
    );
  }
}
