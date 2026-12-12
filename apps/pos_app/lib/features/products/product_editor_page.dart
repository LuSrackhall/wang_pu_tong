// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/product_catalog_controller.dart';
import 'product_formatters.dart';

/// 商品建档 / 编辑表单。
///
/// 改价是独立敏感操作，需在商品详情页填写操作人后执行。
class ProductEditorPage extends ConsumerStatefulWidget {
  const ProductEditorPage({super.key, this.product});

  final ProductRecord? product;

  @override
  ConsumerState<ProductEditorPage> createState() => _ProductEditorPageState();
}

class _ProductEditorPageState extends ConsumerState<ProductEditorPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _skuController;
  late final TextEditingController _nameController;
  late final TextEditingController _categoryController;
  late final TextEditingController _unitController;
  late final TextEditingController _priceController;
  bool _submitting = false;

  bool get _isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _skuController = TextEditingController(text: product?.sku ?? '');
    _nameController = TextEditingController(text: product?.name ?? '');
    _categoryController = TextEditingController(text: product?.category ?? '');
    _unitController = TextEditingController(text: product?.unit ?? '件');
    _priceController = TextEditingController(
      text: product == null ? '' : _plainPrice(product.currentPrice),
    );
  }

  @override
  void dispose() {
    _skuController.dispose();
    _nameController.dispose();
    _categoryController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_isEditing ? '编辑商品' : '新建商品')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            TextFormField(
              key: const ValueKey<String>('product-sku-field'),
              controller: _skuController,
              decoration: const InputDecoration(
                labelText: 'SKU / 条码',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty)
                  ? '请输入 SKU / 条码'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const ValueKey<String>('product-name-field'),
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: '商品名称',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入商品名称' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const ValueKey<String>('product-category-field'),
              controller: _categoryController,
              decoration: const InputDecoration(
                labelText: '分类（可选）',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const ValueKey<String>('product-unit-field'),
              controller: _unitController,
              decoration: const InputDecoration(
                labelText: '单位',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
            ),
            if (!_isEditing) ...<Widget>[
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey<String>('product-price-field'),
                controller: _priceController,
                decoration: const InputDecoration(
                  labelText: '初始售价',
                  prefixText: '¥ ',
                  border: OutlineInputBorder(),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validatePrice,
              ),
            ] else ...<Widget>[
              const SizedBox(height: 16),
              Text(
                '当前售价：${formatMoney(widget.product!.currentPrice)}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '如需改价，请返回详情页使用“改价”操作并填写操作人。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey<String>('product-save-button'),
              onPressed: _submitting ? null : _submit,
              child: Text(_submitting ? '保存中…' : '保存'),
            ),
          ],
        ),
      ),
    );
  }

  String? _validatePrice(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入初始售价';
    }
    final price = double.tryParse(text);
    if (price == null) {
      return '请输入有效金额';
    }
    if (price < 0) {
      return '售价不能为负数';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _submitting = true);
    try {
      final controller = ref.read(productCatalogProvider.notifier);
      if (_isEditing) {
        await controller.updateProduct(
          productId: widget.product!.productId,
          sku: _skuController.text,
          name: _nameController.text,
          category: _categoryController.text,
          unit: _unitController.text,
        );
      } else {
        await controller.createProduct(
          sku: _skuController.text,
          name: _nameController.text,
          category: _categoryController.text,
          unit: _unitController.text,
          initialPrice: double.parse(_priceController.text.trim()),
        );
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
  }

  static String _plainPrice(num value) {
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }
}
