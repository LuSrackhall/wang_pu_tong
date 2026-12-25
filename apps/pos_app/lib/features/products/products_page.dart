// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../backup/data/backup_file_service.dart';
import '../product_package/domain/product_package_template.dart';
import '../product_package/product_package_export_page.dart';
import '../product_package/product_package_import_page.dart';
import 'application/product_catalog_controller.dart';
import 'data/product_repository_provider.dart';
import 'product_detail_page.dart';
import 'product_editor_page.dart';
import 'product_formatters.dart';

/// 商品资料列表页：建档、查看、进入详情编辑与改价。
class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> products = ref.watch(
      productCatalogProvider,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('商品'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('product-refresh'),
            tooltip: '刷新',
            onPressed: () => ref.invalidate(productCatalogProvider),
            icon: const Icon(Icons.refresh),
          ),
          PopupMenuButton<_ProductPackageAction>(
            key: const ValueKey<String>('product-package-menu'),
            tooltip: '商品档案包',
            onSelected: (_ProductPackageAction action) =>
                _onPackageAction(context, ref, action),
            itemBuilder: (BuildContext context) =>
                <PopupMenuEntry<_ProductPackageAction>>[
                  const PopupMenuItem<_ProductPackageAction>(
                    value: _ProductPackageAction.downloadTemplate,
                    child: Text('下载商品档案包模板'),
                  ),
                  const PopupMenuItem<_ProductPackageAction>(
                    value: _ProductPackageAction.importPackage,
                    child: Text('导入商品档案包'),
                  ),
                  const PopupMenuItem<_ProductPackageAction>(
                    value: _ProductPackageAction.exportPackage,
                    child: Text('导出商品档案包'),
                  ),
                ],
          ),
        ],
      ),
      body: products.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => _ProductsErrorView(
          message: '$error',
          onRetry: () {
            ref.invalidate(productRepositoryProvider);
            ref.invalidate(productCatalogProvider);
          },
        ),
        data: (List<StockUnitRecord> items) => items.isEmpty
            ? const _ProductsEmptyView()
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                itemCount: items.length,
                itemBuilder: (BuildContext context, int index) {
                  final product = items[index];
                  return Card(
                    child: ListTile(
                      key: ValueKey<String>(
                        'product-tile-${product.stockUnitId}',
                      ),
                      onTap: () => _openDetail(context, ref, product),
                      leading: CircleAvatar(
                        child: Text(
                          product.name.isEmpty
                              ? '?'
                              : product.name.substring(0, 1),
                        ),
                      ),
                      title: Text(
                        product.name.isEmpty ? '未命名商品' : product.name,
                      ),
                      subtitle: Text(
                        '条码 ${product.barcode}'
                        '${product.category.isEmpty ? '' : ' · ${product.category}'}'
                        '${product.unit.isEmpty ? '' : ' · ${product.unit}'}',
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          Text(
                            formatMoney(product.price),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.active ? '在售' : '已停用',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: product.active
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context).colorScheme.error,
                                ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('product-create-fab'),
        onPressed: () => _openCreate(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('新建商品'),
      ),
    );
  }

  Future<void> _openCreate(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const ProductEditorPage()),
    );
    ref.invalidate(productCatalogProvider);
  }

  Future<void> _onPackageAction(
    BuildContext context,
    WidgetRef ref,
    _ProductPackageAction action,
  ) async {
    switch (action) {
      case _ProductPackageAction.downloadTemplate:
        await _downloadTemplate(context, ref);
      case _ProductPackageAction.importPackage:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const ProductPackageImportPage(),
          ),
        );
      case _ProductPackageAction.exportPackage:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const ProductPackageExportPage(),
          ),
        );
    }
  }

  Future<void> _downloadTemplate(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final String path = await saveProductPackageTemplate(
        ref.read(backupFileServiceProvider),
      );
      messenger.showSnackBar(SnackBar(content: Text('模板已保存：$path')));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('下载模板失败：$error')));
    }
  }

  Future<void> _openDetail(
    BuildContext context,
    WidgetRef ref,
    StockUnitRecord stockUnit,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductDetailPage(
          productId: stockUnit.productId,
          stockUnitId: stockUnit.stockUnitId,
        ),
      ),
    );
    ref.invalidate(productCatalogProvider);
  }
}

/// 商品页 AppBar 的「商品档案包」菜单项。
enum _ProductPackageAction { downloadTemplate, importPackage, exportPackage }

class _ProductsEmptyView extends StatelessWidget {
  const _ProductsEmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.inventory_2_outlined, size: 64),
            const SizedBox(height: 16),
            Text('暂无商品', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '点击右下角“新建商品”开始建档',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductsErrorView extends StatelessWidget {
  const _ProductsErrorView({required this.message, required this.onRetry});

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
            Text('商品数据加载失败', style: Theme.of(context).textTheme.titleLarge),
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
