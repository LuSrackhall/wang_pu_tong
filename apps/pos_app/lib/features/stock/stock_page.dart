// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/stock_controller.dart';
import 'data/stock_repository.dart';
import 'data/stock_repository_provider.dart';
import 'stock_detail_page.dart';
import 'stock_formatters.dart';
import 'stock_movement_page.dart';

/// 库存总览页：展示各商品当前投影库存，负库存标红，并进入流水详情。
class StockPage extends ConsumerWidget {
  const StockPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockItem>> items = ref.watch(stockProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('库存'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('stock-refresh'),
            tooltip: '刷新',
            onPressed: () {
              ref.invalidate(stockRepositoryProvider);
              ref.invalidate(stockProvider);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => _StockErrorView(
          message: '$error',
          onRetry: () {
            ref.invalidate(stockRepositoryProvider);
            ref.invalidate(stockProvider);
          },
        ),
        data: (List<StockItem> list) => list.isEmpty
            ? const _StockEmptyView()
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                itemCount: list.length,
                itemBuilder: (BuildContext context, int index) =>
                    _StockTile(item: list[index]),
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('stock-movement-fab'),
        onPressed: () => _openMovement(context),
        icon: const Icon(Icons.swap_vert),
        label: const Text('出入库'),
      ),
    );
  }

  Future<void> _openMovement(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const StockMovementPage()),
    );
  }
}

class _StockTile extends StatelessWidget {
  const _StockTile({required this.item});

  final StockItem item;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final ProductRecord product = item.product;
    final bool negative = item.isNegative;

    return Card(
      child: ListTile(
        key: ValueKey<String>('stock-tile-${product.productId}'),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => StockDetailPage(productId: product.productId),
          ),
        ),
        leading: CircleAvatar(
          child: Text(
            product.name.isEmpty ? '?' : product.name.substring(0, 1),
          ),
        ),
        title: Text(product.name.isEmpty ? '未命名商品' : product.name),
        subtitle: Text(
          'SKU ${product.sku}'
          '${product.unit.isEmpty ? '' : ' · ${product.unit}'}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (negative) ...<Widget>[
              Icon(
                Icons.warning_amber_rounded,
                key: ValueKey<String>(
                  'stock-negative-icon-${product.productId}',
                ),
                color: colors.error,
              ),
              const SizedBox(width: 4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 52),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      '${formatQuantity(item.quantity)}'
                      '${product.unit.isEmpty ? '' : ' ${product.unit}'}',
                      key: ValueKey<String>(
                        'stock-quantity-${product.productId}',
                      ),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: negative ? colors.error : null,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (item.breakdown.length > 1 &&
                        formatPackagingBreakdown(item.breakdown).isNotEmpty)
                      Text(
                        formatPackagingBreakdown(item.breakdown),
                        key: ValueKey<String>(
                          'stock-breakdown-${product.productId}',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (negative)
                      Text(
                        '负库存',
                        key: ValueKey<String>(
                          'stock-negative-label-${product.productId}',
                        ),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.error,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StockEmptyView extends StatelessWidget {
  const _StockEmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.warehouse_outlined, size: 64),
            const SizedBox(height: 16),
            Text('暂无商品', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '请先在“商品”页建档，再录入入库、出库或盘点。',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _StockErrorView extends StatelessWidget {
  const _StockErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 64),
            const SizedBox(height: 16),
            Text('库存数据加载失败', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
