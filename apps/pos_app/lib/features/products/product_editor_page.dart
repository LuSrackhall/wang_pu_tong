import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../platform/hardware_providers.dart';
import '../../platform/hardware_settings.dart';
import '../../platform/pos_hardware.dart';
import '../scanner/barcode_scan_capability.dart';
import '../scanner/barcode_scan_dialog.dart';
import '../scanner/barcode_scan_formats.dart';
import '../scanner/barcode_scan_subscription.dart';
import '../stock/application/stock_controller.dart';
import '../stock/stock_unit_page.dart';
import 'application/product_catalog_controller.dart';
import 'data/product_repository.dart';
import 'data/product_repository_provider.dart';
import 'product_formatters.dart';

/// 商品建档 / 编辑表单。
///
/// 改价是独立敏感操作，需在商品详情页填写操作人后执行。
class ProductEditorPage extends ConsumerStatefulWidget {
  const ProductEditorPage({
    super.key,
    this.product,
    this.barcodeScanBuilder,
    this.initialSku,
  });

  final ProductRecord? product;
  final BarcodeScanWidgetBuilder? barcodeScanBuilder;
  final String? initialSku;

  @override
  ConsumerState<ProductEditorPage> createState() => _ProductEditorPageState();
}

class _ProductEditorPageState extends ConsumerState<ProductEditorPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final FocusNode _skuFocusNode = FocusNode();
  late final BarcodeScanSubscription _scanSubscription;
  late final TextEditingController _skuController;
  late final TextEditingController _nameController;
  late final TextEditingController _categoryController;
  late final TextEditingController _unitController;
  late final TextEditingController _priceController;
  late final TextEditingController _initialStockController;
  final List<_ProductSpecDraft> _specDrafts = <_ProductSpecDraft>[];
  bool _submitting = false;
  bool _skuScanArmed = false;
  String? _scannerError;

  bool get _isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _skuController = TextEditingController(
      text: product?.sku ?? widget.initialSku?.trim() ?? '',
    );
    _nameController = TextEditingController(text: product?.name ?? '');
    _categoryController = TextEditingController(text: product?.category ?? '');
    _unitController = TextEditingController(text: product?.unit ?? '件');
    _priceController = TextEditingController(
      text: product == null ? '' : _plainPrice(product.currentPrice),
    );
    _initialStockController = TextEditingController();
    _scanSubscription = BarcodeScanSubscription(
      onScan: _handleHardwareScan,
      onErrorChanged: (String? error) {
        if (mounted) {
          setState(() => _scannerError = error);
        }
      },
    );
    if (ref.read(barcodeScanCapabilityProvider) ==
        BarcodeScanCapability.hardwareScanner) {
      _bindHardwareScanner(ref.read(posHardwareProvider));
    }
  }

  @override
  void dispose() {
    unawaited(_scanSubscription.dispose());
    _skuController.dispose();
    _skuFocusNode.dispose();
    _nameController.dispose();
    _categoryController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    _initialStockController.dispose();
    for (final _ProductSpecDraft draft in _specDrafts) {
      draft.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final BarcodeScanCapability scanCapability = ref.watch(
      barcodeScanCapabilityProvider,
    );
    ref.listen<PosHardware>(posHardwareProvider, (
      PosHardware? previous,
      PosHardware next,
    ) {
      _bindHardwareScanner(next);
    });
    return Scaffold(
      appBar: AppBar(title: Text(_isEditing ? '编辑商品' : '新建商品')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            if (_scannerError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  key: const ValueKey<String>('product-scanner-error'),
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.warning_amber_rounded),
                        const SizedBox(width: 8),
                        Expanded(child: Text('扫码枪不可用：$_scannerError')),
                        TextButton(
                          key: const ValueKey<String>('product-scanner-retry'),
                          onPressed: _scanSubscription.hardware == null
                              ? null
                              : () => unawaited(_scanSubscription.retry()),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
              key: const ValueKey<String>('product-sku-field'),
              controller: _skuController,
              focusNode: _skuFocusNode,
              decoration: InputDecoration(
                labelText: '条码',
                border: const OutlineInputBorder(),
                suffixIcon: scanCapability == BarcodeScanCapability.none
                    ? null
                    : Semantics(
                        label: '扫码输入条码',
                        button: true,
                        child: IconButton(
                          key: const ValueKey<String>(
                            'product-sku-scan-button',
                          ),
                          tooltip: '扫码输入条码',
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: _beginSkuScan,
                        ),
                      ),
              ),
              textInputAction: TextInputAction.next,
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入条码' : null,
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
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入单位' : null,
            ),
            if (_isEditing) ...<Widget>[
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
            ],
            if (!_isEditing) ...<Widget>[
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey<String>('product-price-field'),
                controller: _priceController,
                decoration: const InputDecoration(
                  labelText: '售价',
                  prefixText: '¥ ',
                  border: OutlineInputBorder(),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validatePrice,
              ),
              const SizedBox(height: 16),
              ExpansionTile(
                key: const ValueKey<String>('product-add-spec-entry'),
                title: const Text('添加规格（可选）'),
                initiallyExpanded: false,
                children: <Widget>[
                  for (int index = 0; index < _specDrafts.length; index++)
                    _buildSpecRow(index),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey<String>(
                        'product-add-spec-add-button',
                      ),
                      onPressed: _addSpecRow,
                      icon: const Icon(Icons.add),
                      label: const Text('添加一行规格'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ExpansionTile(
                key: const ValueKey<String>('product-advanced-options'),
                title: const Text('高级选项（可选）'),
                initiallyExpanded: false,
                children: <Widget>[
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
                    key: const ValueKey<String>('product-initial-stock-field'),
                    controller: _initialStockController,
                    decoration: const InputDecoration(
                      labelText: '初始库存（可选）',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: _validateInitialStock,
                  ),
                ],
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
            if (_isEditing) ...<Widget>[
              const SizedBox(height: 24),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '规格',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey<String>('product-stock-units-manage'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            StockUnitPage(productId: widget.product!.productId),
                      ),
                    ),
                    child: const Text('管理规格'),
                  ),
                ],
              ),
              _EditorStockUnitList(productId: widget.product!.productId),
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

  Future<void> _beginSkuScan() async {
    final BarcodeScanCapability capability = ref.read(
      barcodeScanCapabilityProvider,
    );
    if (capability == BarcodeScanCapability.camera) {
      final BarcodeScanResult? result = await showBarcodeScanDialog(
        context,
        scannerBuilder: widget.barcodeScanBuilder,
      );
      if (!mounted || result == null) {
        return;
      }
      await _applySkuScan(result.rawValue, format: result.format);
      return;
    }
    if (capability == BarcodeScanCapability.hardwareScanner) {
      if (_skuScanArmed) {
        _skuFocusNode.requestFocus();
        return;
      }
      setState(() => _skuScanArmed = true);
      _skuFocusNode.requestFocus();
    }
  }

  void _bindHardwareScanner(PosHardware hardware) {
    _scanSubscription.bind(hardware);
  }

  void _handleHardwareScan(ScanEvent event) {
    if (!mounted) {
      return;
    }
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    if (!_skuScanArmed) {
      return;
    }
    if (ref.read(hardwareSettingsProvider).scannerMode ==
            ScannerMode.hidKeyboard &&
        _skuFocusNode.hasFocus) {
      return;
    }
    _skuScanArmed = false;
    unawaited(_applySkuScan(event.code));
  }

  Future<void> _applySkuScan(String rawValue, {BarcodeFormat? format}) async {
    if (format != null && !isRetailBarcodeFormat(format)) {
      _showSkuScanMessage('不支持的条码格式：${format.name}');
      return;
    }
    final String value = rawValue.trim();
    if (value.isEmpty) {
      _showSkuScanMessage('扫描结果为空，请重新扫描');
      return;
    }
    final ProductRepository repository = await ref.read(
      productRepositoryProvider.future,
    );
    if (!mounted) {
      return;
    }
    final List<ProductRecord> matches = repository.listProductsBySku(
      value,
      excludeProductId: widget.product?.productId,
    );
    if (matches.length > 1) {
      _showSkuScanMessage('SKU 对应多个商品，请手工选择');
      return;
    }
    if (matches.length == 1) {
      final bool? confirmed = await _showExistingSkuDialog(value);
      if (confirmed != true || !mounted) {
        return;
      }
    }
    _skuController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  Future<bool?> _showExistingSkuDialog(String sku) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text('SKU 已存在：$sku'),
        content: const Text('该 SKU 已被其它商品使用，请选择修改或取消。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('product-sku-exists-cancel-button'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('product-sku-exists-edit-button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('修改'),
          ),
        ],
      ),
    );
  }

  void _showSkuScanMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String? _validatePrice(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入售价';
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

  String? _validateInitialStock(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return null;
    }
    final qty = num.tryParse(text);
    if (qty == null || !qty.isFinite) {
      return '请输入有效数量';
    }
    if (qty < 0) {
      return '初始库存不能为负数';
    }
    return null;
  }

  void _addSpecRow() {
    setState(() => _specDrafts.add(_ProductSpecDraft()));
  }

  void _removeSpecRow(int index) {
    setState(() => _specDrafts.removeAt(index).dispose());
  }

  Widget _buildSpecRow(int index) {
    final _ProductSpecDraft draft = _specDrafts[index];
    return Padding(
      key: ValueKey<String>('product-add-spec-row-$index'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: TextFormField(
              key: ValueKey<String>('product-add-spec-barcode-$index'),
              controller: draft.barcodeController,
              decoration: const InputDecoration(labelText: '条码'),
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入条码' : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              key: ValueKey<String>('product-add-spec-unit-$index'),
              controller: draft.unitController,
              decoration: const InputDecoration(labelText: '单位'),
              validator: (String? value) =>
                  (value == null || value.trim().isEmpty) ? '请输入单位' : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              key: ValueKey<String>('product-add-spec-price-$index'),
              controller: draft.priceController,
              decoration: const InputDecoration(labelText: '售价'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validatePrice,
            ),
          ),
          IconButton(
            key: ValueKey<String>('product-add-spec-remove-$index'),
            tooltip: '删除规格',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _removeSpecRow(index),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _submitting = true);
    try {
      final controller = ref.read(productCatalogProvider.notifier);
      final ProductRecord? created;
      if (_isEditing) {
        await controller.updateProduct(
          productId: widget.product!.productId,
          sku: _skuController.text,
          name: _nameController.text,
          category: _categoryController.text,
          unit: _unitController.text,
        );
        created = null;
      } else {
        created = await controller.createProduct(
          sku: _skuController.text,
          name: _nameController.text,
          category: _categoryController.text,
          unit: _unitController.text,
          initialPrice: Money.tryParseYuan(_priceController.text.trim())!,
          initialStock: num.tryParse(_initialStockController.text.trim()) ?? 0,
        );
        if (_specDrafts.isNotEmpty) {
          final stockController = ref.read(stockProvider.notifier);
          for (final _ProductSpecDraft draft in _specDrafts) {
            await stockController.createStockUnit(
              productId: created.productId,
              barcode: draft.barcodeController.text.trim(),
              unit: draft.unitController.text.trim(),
              priceCents: Money.tryParseYuan(
                draft.priceController.text.trim(),
              )!.cents,
            );
          }
        }
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(created);
    } on ProductValidationException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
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

  static String _plainPrice(Money value) {
    final num yuan = value.toYuan();
    if (yuan == yuan.roundToDouble()) {
      return yuan.toInt().toString();
    }
    return yuan.toString();
  }
}

class _ProductSpecDraft {
  final TextEditingController barcodeController = TextEditingController();
  final TextEditingController unitController = TextEditingController();
  final TextEditingController priceController = TextEditingController();

  void dispose() {
    barcodeController.dispose();
    unitController.dispose();
    priceController.dispose();
  }
}

class _EditorStockUnitList extends ConsumerWidget {
  const _EditorStockUnitList({required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> units = ref.watch(
      stockUnitsProvider(productId),
    );
    return units.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(8),
        child: LinearProgressIndicator(),
      ),
      error: (Object error, StackTrace stackTrace) => Text('规格加载失败：$error'),
      data: (List<StockUnitRecord> list) => list.isEmpty
          ? const Text('暂无规格')
          : Column(
              children: <Widget>[
                for (final StockUnitRecord unit in list)
                  ListTile(
                    key: ValueKey<String>(
                      'product-stock-unit-${unit.stockUnitId}',
                    ),
                    title: Text('条码 ${unit.barcode} · ${unit.unit}'),
                    subtitle: Text('售价 ${formatMoney(unit.price)}'),
                    trailing: Text(unit.active ? '启用' : '已停用'),
                  ),
              ],
            ),
    );
  }
}
