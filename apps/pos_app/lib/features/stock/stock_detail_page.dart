// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import '../products/product_formatters.dart';
import 'stock_formatters.dart';
import 'stock_movement_page.dart';
import 'stock_unpack_page.dart';

/// 规格详情页：当前投影库存、负库存提示与完整库存流水。
class StockDetailPage extends ConsumerWidget {
  const StockDetailPage({super.key, required this.stockUnitId});

  final String stockUnitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<StockItem?> item = ref.watch(
      stockItemProvider(stockUnitId),
    );
    final AsyncValue<List<StockMovementRecord>> movements = ref.watch(
      stockMovementsProvider(stockUnitId),
    );
    final AsyncValue<List<StockUnpackRecord>> unpacks = ref.watch(
      stockUnpacksProvider(stockUnitId),
    );
    final List<InventoryConflictRecord> conflicts =
        ref.watch(inventoryConflictsProvider(stockUnitId)).value ??
        const <InventoryConflictRecord>[];
    final List<StockItem> stockItems =
        ref.watch(stockProvider).value ?? const <StockItem>[];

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
            ? const Center(child: Text('规格不存在或已被移除'))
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
                      OutlinedButton.icon(
                        key: const ValueKey<String>('stock-unpack-button'),
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                StockUnpackPage(sourceStockUnitId: stockUnitId),
                          ),
                        ),
                        icon: const Icon(Icons.unarchive_outlined),
                        label: const Text('拆箱'),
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
                                _StockMovementCard(record: record),
                            ],
                          ),
                  ),
                  if (conflicts.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 24),
                    for (final InventoryConflictRecord conflict in conflicts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          key: ValueKey<String>(
                            'stock-detail-conflict-${conflict.eventId}',
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              '拆箱单未生效：${conflict.reason}'
                              '（源规格库存 ${formatQuantity(conflict.available)}，'
                              '需 ≥${formatQuantity(conflict.requiredQty)}）'
                              ' · 事件 ${conflict.eventId}',
                            ),
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 24),
                  Text('拆箱单', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  unpacks.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (Object error, StackTrace stackTrace) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('拆箱单加载失败：$error'),
                    ),
                    data: (List<StockUnpackRecord> records) => records.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('暂无拆箱单'),
                          )
                        : Column(
                            children: <Widget>[
                              for (final StockUnpackRecord record
                                  in records.reversed)
                                _StockUnpackCard(
                                  record: record,
                                  productName: value.product.name,
                                  sourceLabel: _stockUnitLabel(
                                    stockItems,
                                    record.sourceStockUnitId,
                                  ),
                                  targetLabel: _stockUnitLabel(
                                    stockItems,
                                    record.targetStockUnitId,
                                  ),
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
          stockUnitId: stockUnitId,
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
    final ProductRecord product = item.product;
    final StockUnitRecord stockUnit = item.stockUnit;
    return Card(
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
              '条码 ${stockUnit.barcode} · 单位 ${stockUnit.unit}'
              ' · 售价 ${formatMoney(stockUnit.price)}',
              key: const ValueKey<String>('stock-detail-barcode'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text('当前库存：', style: Theme.of(context).textTheme.titleMedium),
                Text(
                  '${formatQuantity(item.quantity)}'
                  '${stockUnit.unit.isEmpty ? '' : ' ${stockUnit.unit}'}',
                  key: const ValueKey<String>('stock-detail-quantity'),
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StockMovementCard extends StatelessWidget {
  const _StockMovementCard({required this.record});

  final StockMovementRecord record;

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

String _stockUnitLabel(List<StockItem> items, String stockUnitId) {
  for (final StockItem item in items) {
    if (item.stockUnit.stockUnitId == stockUnitId) {
      return '${item.stockUnit.barcode} · ${item.stockUnit.unit}';
    }
  }
  return stockUnitId;
}

class _StockUnpackCard extends StatelessWidget {
  const _StockUnpackCard({
    required this.record,
    required this.productName,
    required this.sourceLabel,
    required this.targetLabel,
  });

  final StockUnpackRecord record;
  final String productName;
  final String sourceLabel;
  final String targetLabel;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: ValueKey<String>('stock-unpack-card-${record.unpackId}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '拆箱单号：${record.unpackId}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text('时间：${formatStockDateTime(record.occurredAt)}'),
            Text('商品：$productName'),
            Text('源规格：$sourceLabel'),
            Text('目标规格：$targetLabel'),
            Text('实点数量：${record.actualQty}'),
            Text('操作人：${record.operatorId}'),
            if (record.authorizedBy.isNotEmpty)
              Text('授权人：${record.authorizedBy}'),
            if (record.note.isNotEmpty) Text('备注：${record.note}'),
          ],
        ),
      ),
    );
  }
}
