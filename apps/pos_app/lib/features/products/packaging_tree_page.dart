// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/product_catalog_controller.dart';
import 'data/product_repository.dart';
import 'product_formatters.dart';
import 'widgets/price_change_dialog.dart';

/// 包装形态树管理页：包装形态（名称/条码/售价）、包装层级边与结构校验。
class PackagingTreePage extends ConsumerWidget {
  const PackagingTreePage({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ProductDetail?> detail = ref.watch(
      productDetailProvider(productId),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('包装形态')),
      body: detail.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            Center(child: Text('包装形态加载失败：$error')),
        data: (ProductDetail? value) => value == null
            ? const Center(child: Text('商品不存在或已被移除'))
            : _PackagingTreeBody(detail: value),
      ),
    );
  }
}

class _PackagingTreeBody extends ConsumerWidget {
  const _PackagingTreeBody({required this.detail});

  final ProductDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = formatPackagingChain(detail.forms, detail.edges);
    final ordered = _treeOrderedForms(detail.forms, detail.edges);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        if (detail.integrityIssues.isNotEmpty)
          Card(
            key: const ValueKey<String>('packaging-integrity-issues'),
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '包装结构异常',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final issue in detail.integrityIssues)
                    Text('· ${issue.message}'),
                ],
              ),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              summary ?? '包装结构不完整（需为单根单叶的包装层级树）',
              key: const ValueKey<String>('packaging-tree-summary'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '包装形态',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            TextButton.icon(
              key: const ValueKey<String>('packaging-add-form'),
              onPressed: () => _addForm(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('添加形态'),
            ),
          ],
        ),
        for (final form in ordered) _buildFormCard(context, ref, form),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '包装层级',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            TextButton.icon(
              key: const ValueKey<String>('packaging-add-edge'),
              onPressed: () => _addEdge(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('添加层级边'),
            ),
          ],
        ),
        for (final edge in detail.edges.where((edge) => !edge.removed))
          Card(
            key: ValueKey<String>('packaging-edge-${edge.edgeId}'),
            child: ListTile(
              title: Text(
                '${_formName(detail.forms, edge.parentFormId)} → '
                '${_formName(detail.forms, edge.childFormId)} · 含量 ${edge.qty}',
              ),
              subtitle: Text(
                '1 个${_formName(detail.forms, edge.parentFormId)} = ${edge.qty} 个${_formName(detail.forms, edge.childFormId)}',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextButton(
                    key: ValueKey<String>('packaging-edge-edit-${edge.edgeId}'),
                    onPressed: () => _editEdgeQty(context, ref, edge),
                    child: const Text('改含量'),
                  ),
                  IconButton(
                    key: ValueKey<String>(
                      'packaging-edge-remove-${edge.edgeId}',
                    ),
                    tooltip: '移除层级边',
                    onPressed: () => _removeEdge(context, ref, edge),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFormCard(
    BuildContext context,
    WidgetRef ref,
    PackagingFormRecord form,
  ) {
    final isLeaf = isLeafPackagingForm(form.formId, detail.edges);
    final bindings = detail.bindings
        .where((binding) => !binding.removed && binding.formId == form.formId)
        .toList();
    return Card(
      key: ValueKey<String>('packaging-form-card-${form.formId}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    form.name,
                    key: ValueKey<String>(
                      'packaging-form-title-${form.formId}',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (isLeaf) const Chip(label: Text('叶（最小可售形态）')),
                if (!form.active) const Chip(label: Text('已停用')),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '售价 ${formatMoney(form.price)} · 1 个 = ${leafQtyOfForm(form.formId)} 叶件',
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: <Widget>[
                for (final binding in bindings)
                  InputChip(
                    key: ValueKey<String>(
                      'packaging-binding-${binding.bindingId}',
                    ),
                    label: Text(binding.barcode),
                    onDeleted: () => _removeBinding(context, ref, binding),
                  ),
                TextButton(
                  key: ValueKey<String>('packaging-add-binding-${form.formId}'),
                  onPressed: () => _addBinding(context, ref, form),
                  child: const Text('添加条码'),
                ),
              ],
            ),
            Row(
              children: <Widget>[
                TextButton(
                  key: ValueKey<String>('packaging-rename-${form.formId}'),
                  onPressed: () => _renameForm(context, ref, form),
                  child: const Text('改名'),
                ),
                TextButton(
                  key: ValueKey<String>(
                    'packaging-change-price-${form.formId}',
                  ),
                  onPressed: () => _changePrice(context, ref, form),
                  child: const Text('改价'),
                ),
                TextButton(
                  key: ValueKey<String>(
                    'packaging-toggle-active-${form.formId}',
                  ),
                  onPressed: () => _toggleActive(context, ref, form),
                  child: Text(form.active ? '停用' : '启用'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int leafQtyOfForm(String formId) {
    final form = detail.forms
        .where((form) => form.formId == formId)
        .firstOrNull;
    if (form == null) {
      return 1;
    }
    return _leafQty(detail.forms, detail.edges, formId) ?? 0;
  }

  String _formName(List<PackagingFormRecord> forms, String formId) {
    for (final form in forms) {
      if (form.formId == formId) {
        return form.name;
      }
    }
    return formId;
  }

  Future<void> _addForm(BuildContext context, WidgetRef ref) async {
    final name = await _promptText(
      context,
      title: '添加包装形态',
      label: '形态名称（如 条 / 盒 / 支）',
    );
    if (name == null || name.trim().isEmpty) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    final priceText = await _promptText(
      context,
      title: '添加包装形态',
      label: '售价',
      initial: '0',
    );
    if (priceText == null) {
      return;
    }
    final price = Money.tryParseYuan(priceText.trim());
    if (price == null) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .createPackagingForm(
            productId: detail.product.productId,
            name: name,
            initialPrice: price,
          );
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('添加失败：$error')));
      }
    }
  }

  Future<void> _renameForm(
    BuildContext context,
    WidgetRef ref,
    PackagingFormRecord form,
  ) async {
    final name = await _promptText(
      context,
      title: '修改形态名称',
      label: '形态名称',
      initial: form.name,
    );
    if (name == null) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .updatePackagingForm(formId: form.formId, name: name);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('改名失败：$error')));
      }
    }
  }

  Future<void> _changePrice(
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
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('改价失败：$error')));
      }
    }
  }

  Future<void> _addBinding(
    BuildContext context,
    WidgetRef ref,
    PackagingFormRecord form,
  ) async {
    final barcode = await _promptText(context, title: '添加条码', label: '条码');
    if (barcode == null || barcode.trim().isEmpty) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .addBarcodeBinding(formId: form.formId, barcode: barcode);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('添加条码失败：$error')));
      }
    }
  }

  Future<void> _removeBinding(
    BuildContext context,
    WidgetRef ref,
    BarcodeBindingRecord binding,
  ) async {
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .removeBarcodeBinding(bindingId: binding.bindingId);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('删除条码失败：$error')));
      }
    }
  }

  Future<void> _toggleActive(
    BuildContext context,
    WidgetRef ref,
    PackagingFormRecord form,
  ) async {
    try {
      if (form.active) {
        await ref
            .read(productCatalogProvider.notifier)
            .deactivatePackagingForm(formId: form.formId, reason: '停用');
      } else {
        await ref
            .read(productCatalogProvider.notifier)
            .updatePackagingForm(formId: form.formId, active: true);
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }

  Future<void> _addEdge(BuildContext context, WidgetRef ref) async {
    final request = await showDialog<_EdgeRequest>(
      context: context,
      builder: (BuildContext dialogContext) =>
          _AddEdgeDialog(forms: detail.forms),
    );
    if (request == null) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .createPackagingEdge(
            parentFormId: request.parentFormId,
            childFormId: request.childFormId,
            qty: request.qty,
          );
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('添加层级边失败：$error')));
      }
    }
  }

  Future<void> _editEdgeQty(
    BuildContext context,
    WidgetRef ref,
    PackagingEdgeRecord edge,
  ) async {
    final text = await _promptText(
      context,
      title: '修改含量',
      label: '1 个上级 = ? 个下级',
      initial: '${edge.qty}',
    );
    if (text == null) {
      return;
    }
    final qty = int.tryParse(text.trim());
    if (qty == null) {
      return;
    }
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .updatePackagingEdge(edgeId: edge.edgeId, qty: qty);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('修改含量失败：$error')));
      }
    }
  }

  Future<void> _removeEdge(
    BuildContext context,
    WidgetRef ref,
    PackagingEdgeRecord edge,
  ) async {
    try {
      await ref
          .read(productCatalogProvider.notifier)
          .removePackagingEdge(edgeId: edge.edgeId);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('移除层级边失败：$error')));
      }
    }
  }
}

class _EdgeRequest {
  const _EdgeRequest({
    required this.parentFormId,
    required this.childFormId,
    required this.qty,
  });

  final String parentFormId;
  final String childFormId;
  final int qty;
}

class _AddEdgeDialog extends StatefulWidget {
  const _AddEdgeDialog({required this.forms});

  final List<PackagingFormRecord> forms;

  @override
  State<_AddEdgeDialog> createState() => _AddEdgeDialogState();
}

class _AddEdgeDialogState extends State<_AddEdgeDialog> {
  String? _parentFormId;
  String? _childFormId;
  final TextEditingController _qtyController = TextEditingController();

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('添加层级边'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DropdownButton<String>(
            key: const ValueKey<String>('packaging-edge-parent'),
            value: _parentFormId,
            isExpanded: true,
            hint: const Text('上级形态'),
            items: <DropdownMenuItem<String>>[
              for (final form in widget.forms)
                DropdownMenuItem<String>(
                  value: form.formId,
                  child: Text(form.name),
                ),
            ],
            onChanged: (String? value) => setState(() => _parentFormId = value),
          ),
          DropdownButton<String>(
            key: const ValueKey<String>('packaging-edge-child'),
            value: _childFormId,
            isExpanded: true,
            hint: const Text('下级形态'),
            items: <DropdownMenuItem<String>>[
              for (final form in widget.forms)
                DropdownMenuItem<String>(
                  value: form.formId,
                  child: Text(form.name),
                ),
            ],
            onChanged: (String? value) => setState(() => _childFormId = value),
          ),
          TextField(
            key: const ValueKey<String>('packaging-edge-qty'),
            controller: _qtyController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '含量（1 个上级 = ? 个下级）'),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('packaging-edge-confirm'),
          onPressed: () {
            final qty = int.tryParse(_qtyController.text.trim());
            if (_parentFormId == null || _childFormId == null || qty == null) {
              return;
            }
            Navigator.of(context).pop(
              _EdgeRequest(
                parentFormId: _parentFormId!,
                childFormId: _childFormId!,
                qty: qty,
              ),
            );
          },
          child: const Text('确认'),
        ),
      ],
    );
  }
}

Future<String?> _promptText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) =>
        _TextPromptDialog(title: title, label: label, initial: initial),
  );
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.label,
    required this.initial,
  });

  final String title;
  final String label;
  final String initial;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey<String>('packaging-dialog-input'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: widget.label),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('packaging-dialog-confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('确认'),
        ),
      ],
    );
  }
}

List<PackagingFormRecord> _treeOrderedForms(
  List<PackagingFormRecord> forms,
  List<PackagingEdgeRecord> edges,
) {
  final byId = <String, PackagingFormRecord>{
    for (final form in forms) form.formId: form,
  };
  final incoming = <String>{
    for (final edge in edges)
      if (!edge.removed) edge.childFormId,
  };
  final roots = forms.where((form) => !incoming.contains(form.formId)).toList();
  final ordered = <PackagingFormRecord>[];
  final seen = <String>{};
  void visit(PackagingFormRecord form) {
    if (!seen.add(form.formId)) {
      return;
    }
    ordered.add(form);
    final children = edges
        .where((edge) => !edge.removed && edge.parentFormId == form.formId)
        .map((edge) => byId[edge.childFormId])
        .whereType<PackagingFormRecord>()
        .toList();
    children.sort((a, b) => a.name.compareTo(b.name));
    for (final child in children) {
      visit(child);
    }
  }

  for (final root in roots) {
    visit(root);
  }
  for (final form in forms) {
    visit(form);
  }
  return ordered;
}

int? _leafQty(
  List<PackagingFormRecord> forms,
  List<PackagingEdgeRecord> edges,
  String formId,
) {
  final children = edges
      .where((edge) => !edge.removed && edge.parentFormId == formId)
      .toList();
  if (children.isEmpty) {
    return 1;
  }
  if (children.length != 1) {
    return null;
  }
  final childQty = _leafQty(forms, edges, children.single.childFormId);
  if (childQty == null) {
    return null;
  }
  return children.single.qty * childQty;
}
