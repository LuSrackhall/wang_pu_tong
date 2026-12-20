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
    final String query = ref.watch(productSearchQueryProvider);
    final AsyncValue<List<ProductRecord>> products = query.trim().isEmpty
        ? ref.watch(productCatalogProvider)
        : ref.watch(productSearchProvider(query.trim()));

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
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              key: const ValueKey<String>('product-search-field'),
              decoration: const InputDecoration(
                hintText: '搜索形态名 / 条码',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (String value) {
                ref.read(productSearchQueryProvider.notifier).state = value;
              },
            ),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (Object error, StackTrace stackTrace) =>
                  _ProductsErrorView(
                    message: '$error',
                    onRetry: () {
                      ref.invalidate(productRepositoryProvider);
                      ref.invalidate(productCatalogProvider);
                    },
                  ),
              data: (List<ProductRecord> items) => items.isEmpty
                  ? const _ProductsEmptyView()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                      itemCount: items.length,
                      itemBuilder: (BuildContext context, int index) {
                        final product = items[index];
                        return Card(
                          child: ListTile(
                            key: ValueKey<String>(
                              'product-tile-${product.productId}',
                            ),
                            onTap: () =>
                                _openDetail(context, product.productId),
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
                            subtitle: _ProductSubtitle(product: product),
                            trailing: _ProductTrailing(product: product),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('product-create-fab'),
        onPressed: () => _openCreate(context),
        icon: const Icon(Icons.add),
        label: const Text('新建商品'),
      ),
    );
  }

  Future<void> _openCreate(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const ProductEditorPage()),
    );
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

  Future<void> _openDetail(BuildContext context, String productId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductDetailPage(productId: productId),
      ),
    );
  }
}

/// 商品列表副标题：包装树摘要（1 条 = 10 盒 = 200 支）与分类。
class _ProductSubtitle extends ConsumerWidget {
  const _ProductSubtitle({required this.product});

  final ProductRecord product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(productDetailProvider(product.productId)).value;
    final summary = detail == null
        ? null
        : formatPackagingChain(detail.forms, detail.edges);
    final parts = <String>[
      if (summary != null && summary.isNotEmpty) summary,
      if (product.category.isNotEmpty) product.category,
    ];
    return Text(parts.join(' · '));
  }
}

class _ProductTrailing extends ConsumerWidget {
  const _ProductTrailing({required this.product});

  final ProductRecord product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(productDetailProvider(product.productId)).value;
    final Money price = detail != null && detail.forms.isNotEmpty
        ? detail.forms.first.price
        : product.currentPrice;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Text(
          formatMoney(price),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 2),
        Text(
          product.active ? '在售' : '已停用',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: product.active
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.error,
          ),
        ),
      ],
    );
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
