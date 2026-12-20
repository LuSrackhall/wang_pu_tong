// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/product_catalog_controller.dart';
import 'data/product_repository.dart';
import 'packaging_tree_page.dart';
import 'product_editor_page.dart';
import 'product_formatters.dart';
import 'widgets/price_change_dialog.dart';

/// 商品详情页：资料、包装形态树、启停、改价与价格历史。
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
    final summary = formatPackagingChain(detail.forms, detail.edges);
    final formNames = <String, String>{
      for (final form in detail.forms) form.formId: form.name,
    };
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
                      label: Text(product.active ? '在售' : '已停用'),
                      backgroundColor: product.active
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : Theme.of(context).colorScheme.errorContainer,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (product.sku.isNotEmpty)
                  _InfoRow(label: 'SKU', value: product.sku),
                _InfoRow(
                  label: '分类',
                  value: product.category.isEmpty ? '未分类' : product.category,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          key: const ValueKey<String>('product-packaging-card'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('包装形态', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  summary ?? '包装结构不完整',
                  key: const ValueKey<String>('packaging-tree-summary'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (detail.integrityIssues.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    '包装结构异常',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  for (final issue in detail.integrityIssues)
                    Text('· ${issue.message}'),
                ],
                const SizedBox(height: 8),
                for (final form in detail.forms)
                  _PackagingFormRow(
                    form: form,
                    detail: detail,
                    onChangePrice: () => _changeFormPrice(context, ref, form),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey<String>('packaging-tree-manage'),
                  onPressed: () => _managePackaging(context),
                  icon: const Icon(Icons.account_tree_outlined),
                  label: const Text('管理包装形态'),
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
              onPressed: () => _editProduct(context),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑资料'),
            ),
            OutlinedButton.icon(
              key: const ValueKey<String>('product-toggle-active'),
              onPressed: () => _toggleActive(context, ref),
              icon: Icon(
                product.active
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              label: Text(product.active ? '停用商品' : '启用商品'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text('价格历史', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          '每个包装形态有自己独立的价目与价格历史；改价保留旧价、新价、操作人与时间。',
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
                  '${formatMoney(change.oldPrice)} → ${formatMoney(change.newPrice)}'
                  '${change.formId == null ? '' : '（${formNames[change.formId] ?? '包装形态'}）'}',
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

  Future<void> _managePackaging(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PackagingTreePage(productId: detail.product.productId),
      ),
    );
  }

  Future<void> _changeFormPrice(
    BuildContext context,
    WidgetRef ref,
    PackagingFormRecord form,
  ) async {
    final request = await showPriceChangeDialog(
      context,
      product: detail.product,
      form: form,
    );
    if (request == null) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .changeFormPrice(
            formId: form.formId,
            newPrice: request.newPrice,
            operatorId: request.operatorId,
          );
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

  Future<void> _changePrice(BuildContext context, WidgetRef ref) async {
    final forms = detail.forms.where((form) => form.active).toList();
    if (forms.isEmpty) {
      return;
    }
    final form = forms.length == 1
        ? forms.single
        : await showDialog<PackagingFormRecord>(
            context: context,
            builder: (BuildContext dialogContext) => SimpleDialog(
              title: const Text('选择要改价的包装形态'),
              children: <Widget>[
                for (final candidate in forms)
                  SimpleDialogOption(
                    onPressed: () => Navigator.of(dialogContext).pop(candidate),
                    child: Text(
                      '${candidate.name}（${formatMoney(candidate.price)}）',
                    ),
                  ),
              ],
            ),
          );
    if (form == null || !context.mounted) {
      return;
    }
    await _changeFormPrice(context, ref, form);
  }

  Future<void> _editProduct(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductEditorPage(product: detail.product),
      ),
    );
  }

  Future<void> _toggleActive(BuildContext context, WidgetRef ref) async {
    final bool nextActive = !detail.product.active;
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

class _PackagingFormRow extends StatelessWidget {
  const _PackagingFormRow({
    required this.form,
    required this.detail,
    required this.onChangePrice,
  });

  final PackagingFormRecord form;
  final ProductDetail detail;
  final VoidCallback onChangePrice;

  @override
  Widget build(BuildContext context) {
    final bindings = detail.bindings
        .where((binding) => !binding.removed && binding.formId == form.formId)
        .toList();
    return ListTile(
      key: ValueKey<String>('packaging-form-row-${form.formId}'),
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${form.name}${form.active ? '' : '（已停用）'} · ${formatMoney(form.price)}',
      ),
      subtitle: Text(
        bindings.isEmpty
            ? '无条码'
            : '条码：${bindings.map((binding) => binding.barcode).join('、')}',
      ),
      trailing: TextButton(
        key: ValueKey<String>('packaging-form-change-price-${form.formId}'),
        onPressed: onChangePrice,
        child: const Text('改价'),
      ),
    );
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
