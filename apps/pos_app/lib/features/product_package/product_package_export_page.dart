// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../backup/data/backup_file_service.dart';
import '../products/application/product_catalog_controller.dart';
import '../stock/application/stock_controller.dart';
import '../store_identity/application/store_identity_providers.dart';
import 'application/product_package_controller.dart';
import 'data/product_package_export_service.dart';
import 'domain/product_package_exporter.dart';

/// 商品档案包导出页：范围选择 → 导出前提示 → 保存/分享 → 显示路径。
class ProductPackageExportPage extends ConsumerStatefulWidget {
  const ProductPackageExportPage({super.key});

  @override
  ConsumerState<ProductPackageExportPage> createState() =>
      _ProductPackageExportPageState();
}

class _ProductPackageExportPageState
    extends ConsumerState<ProductPackageExportPage> {
  ProductPackageExportScope _scope = ProductPackageExportScope.all;
  bool _exporting = false;
  String? _errorText;
  ProductPackageExportResult? _lastExport;

  Future<void> _export() async {
    setState(() {
      _errorText = null;
      _exporting = true;
    });
    try {
      final List<StockUnitRecord> products = await ref.read(
        productCatalogProvider.future,
      );
      final List<StockUnitPairRecord> pairs =
          (await ref.read(allStockUnitPairsProvider.future))
              .where((StockUnitPairRecord pair) => pair.active)
              .toList(growable: false);
      final String? storeId = await _storeId();
      final ProductPackageExportResult result = await ref
          .read(productPackageExportServiceProvider)
          .export(
            products: products,
            scope: _scope,
            pairs: pairs,
            storeId: storeId,
          );
      if (mounted) {
        setState(() => _lastExport = result);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorText = '导出失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<String?> _storeId() async {
    try {
      return (await ref.read(storeIdentityProvider.future)).storeId;
    } catch (_) {
      return null;
    }
  }

  Future<void> _share() async {
    final ProductPackageExportResult? export = _lastExport;
    if (export == null) {
      return;
    }
    try {
      await ref.read(backupFileServiceProvider).shareFile(export.path);
    } catch (error) {
      if (mounted) {
        setState(() => _errorText = '分享失败：$error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('导出商品档案包')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('导出范围', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  SegmentedButton<ProductPackageExportScope>(
                    key: const ValueKey<String>('product-package-export-scope'),
                    segments: const <ButtonSegment<ProductPackageExportScope>>[
                      ButtonSegment<ProductPackageExportScope>(
                        value: ProductPackageExportScope.all,
                        label: Text('全量'),
                      ),
                      ButtonSegment<ProductPackageExportScope>(
                        value: ProductPackageExportScope.currentFilter,
                        label: Text('当前筛选'),
                      ),
                      ButtonSegment<ProductPackageExportScope>(
                        value: ProductPackageExportScope.selected,
                        label: Text('选中'),
                      ),
                    ],
                    selected: <ProductPackageExportScope>{_scope},
                    onSelectionChanged: (Set<ProductPackageExportScope> value) {
                      if (value.isNotEmpty) {
                        setState(() => _scope = value.first);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '默认导出全量商品（含停用，状态列标明）。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '导出范围外成员不随包带出：仅成员全在范围内的同款组与双端都在范围内的拆箱搭配会保留；当前筛选/选中导出可能丢失部分关联。',
                    key: const ValueKey<String>(
                      'product-package-export-scope-hint',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey<String>(
                      'product-package-export-warning',
                    ),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(productPackageExportWarning),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      FilledButton.icon(
                        key: const ValueKey<String>(
                          'product-package-export-start',
                        ),
                        onPressed: _exporting ? null : _export,
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('保存并分享'),
                      ),
                      if (_lastExport != null) ...<Widget>[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          key: const ValueKey<String>(
                            'product-package-export-share',
                          ),
                          onPressed: _exporting ? null : _share,
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('再次分享'),
                        ),
                      ],
                    ],
                  ),
                  if (_lastExport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '已导出 ${_lastExport!.count} 个商品\n'
                      '文件：${_lastExport!.path}\n'
                      '关联同款组 ${_lastExport!.groupCount} 组、拆箱搭配 ${_lastExport!.pairCount} 条',
                      key: const ValueKey<String>(
                        'product-package-export-result',
                      ),
                    ),
                  ],
                  if (_errorText != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      _errorText!,
                      key: const ValueKey<String>(
                        'product-package-export-error',
                      ),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
