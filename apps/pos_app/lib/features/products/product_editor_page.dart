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
import '../stock/link_existing_stock_units_dialog.dart';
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
    this.stockUnit,
    this.barcodeScanBuilder,
    this.initialSku,
  });

  final ProductRecord? product;
  final StockUnitRecord? stockUnit;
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
  bool _submitting = false;
  bool _skuScanArmed = false;
  String? _scannerError;

  bool get _isEditing => widget.stockUnit != null || widget.product != null;

  String get _productIdForEdit =>
      widget.stockUnit?.productId ?? widget.product!.productId;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _skuController = TextEditingController(
      text: widget.stockUnit?.barcode ?? widget.initialSku?.trim() ?? '',
    );
    _nameController = TextEditingController(
      text: widget.stockUnit?.name ?? product?.name ?? '',
    );
    _categoryController = TextEditingController(
      text: widget.stockUnit?.category ?? product?.category ?? '',
    );
    _unitController = TextEditingController(
      text: widget.stockUnit?.unit ?? '件',
    );
    _priceController = TextEditingController(
      text: widget.stockUnit == null
          ? ''
          : _plainPrice(widget.stockUnit!.price),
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
            if (!_isEditing) ...<Widget>[
              const SizedBox(height: 16),
              ExpansionTile(
                key: const ValueKey<String>('product-join-group-entry'),
                title: const Text('添加规格（可选）'),
                initiallyExpanded: false,
                children: <Widget>[
                  _JoinGroupCandidates(
                    formKey: _formKey,
                    nameController: _nameController,
                    categoryController: _categoryController,
                    skuController: _skuController,
                    unitController: _unitController,
                    priceController: _priceController,
                    initialStockController: _initialStockController,
                  ),
                ],
              ),
            ],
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
                if (!_isEditing) ...<Widget>[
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
              ],
            ),
            if (_isEditing) ...<Widget>[
              const SizedBox(height: 16),
              Text(
                '当前售价：${widget.stockUnit == null ? '—' : formatMoney(widget.stockUnit!.price)}',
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
                    onPressed: () async {
                      final Object? result = await Navigator.of(context)
                          .push<Object?>(
                            MaterialPageRoute<Object?>(
                              builder: (_) =>
                                  StockUnitPage(productId: _productIdForEdit),
                            ),
                          );
                      if (!context.mounted) {
                        return;
                      }
                      if (result == stockUnitProductDeletedRouteResult &&
                          Navigator.of(context).canPop()) {
                        Navigator.of(
                          context,
                        ).pop(stockUnitProductDeletedRouteResult);
                      }
                    },
                    child: const Text('管理规格'),
                  ),
                  TextButton(
                    key: const ValueKey<String>(
                      'product-link-existing-specs-button',
                    ),
                    onPressed: () => _openLinkExistingSpecs(context),
                    child: const Text('关联已有规格'),
                  ),
                ],
              ),
              _EditorStockUnitList(productId: _productIdForEdit),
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

  Future<void> _openLinkExistingSpecs(BuildContext context) async {
    final List<StockUnitRecord> units =
        (await ref.read(productRepositoryProvider.future))
            .listStockUnits()
            .where((StockUnitRecord u) => u.productId == _productIdForEdit)
            .toList(growable: false);
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => LinkExistingStockUnitsDialog(
        currentStockUnitIds: units
            .map((StockUnitRecord unit) => unit.stockUnitId)
            .toSet(),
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
    final List<StockUnitRecord> matches = repository.listStockUnitsByBarcode(
      value,
      excludeStockUnitId: widget.stockUnit?.stockUnitId,
    );
    if (matches.length > 1) {
      _showSkuScanMessage('条码对应多个商品，请手工选择');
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
        title: Text('条码已存在：$sku'),
        content: const Text('该条码已被其它商品使用，请选择修改或取消。'),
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

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _submitting = true);
    try {
      final controller = ref.read(productCatalogProvider.notifier);
      final StockUnitRecord? created;
      if (_isEditing) {
        final String newBarcode = _skuController.text.trim();
        final String newUnit = _unitController.text.trim();
        StockUnitRecord? currentUnit = widget.stockUnit;
        if (currentUnit == null) {
          final units = (await ref.read(productRepositoryProvider.future))
              .listStockUnits()
              .where((StockUnitRecord u) => u.productId == _productIdForEdit)
              .toList(growable: false);
          currentUnit = units.isEmpty ? null : units.first;
          if (!mounted) {
            return;
          }
        }
        if (currentUnit != null &&
            (newBarcode != currentUnit.barcode ||
                newUnit != currentUnit.unit ||
                (Money.tryParseYuan(_priceController.text.trim())?.cents ??
                        currentUnit.priceCents) !=
                    currentUnit.priceCents)) {
          await ref
              .read(stockProvider.notifier)
              .updateStockUnit(
                stockUnitId: currentUnit.stockUnitId,
                barcode: newBarcode != currentUnit.barcode ? newBarcode : null,
                unit: newUnit != currentUnit.unit ? newUnit : null,
                priceCents: Money.tryParseYuan(
                  _priceController.text.trim(),
                )?.cents,
              );
        }
        await controller.updateProduct(
          productId: _productIdForEdit,
          name: _nameController.text,
          category: _categoryController.text,
        );
        created = null;
      } else {
        created = await controller.createStockUnit(
          name: _nameController.text,
          category: _categoryController.text,
          barcode: _skuController.text,
          unit: _unitController.text,
          price: Money.tryParseYuan(_priceController.text.trim())!,
          initialStock: num.tryParse(_initialStockController.text.trim()) ?? 0,
        );
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(created);
    } on StockUnitConflictException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _submitting = false);
      final String message = error.message.contains(' / ')
          ? '条码已存在：${_skuController.text.trim()}'
          : error.message;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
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

class _JoinGroupCandidates extends ConsumerWidget {
  const _JoinGroupCandidates({
    required this.formKey,
    required this.nameController,
    required this.categoryController,
    required this.skuController,
    required this.unitController,
    required this.priceController,
    required this.initialStockController,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController nameController;
  final TextEditingController categoryController;
  final TextEditingController skuController;
  final TextEditingController unitController;
  final TextEditingController priceController;
  final TextEditingController initialStockController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<StockUnitRecord>> candidates = ref.watch(
      allStockUnitsProvider,
    );
    return candidates.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(8),
        child: LinearProgressIndicator(),
      ),
      error: (Object error, StackTrace stackTrace) => Text('规格加载失败：$error'),
      data: (List<StockUnitRecord> list) {
        if (list.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Text('暂无可选规格'),
          );
        }
        return Column(
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '从已有规格中点选添加，无需重复录入条码/单位/售价',
                style: TextStyle(fontSize: 12),
              ),
            ),
            for (final StockUnitRecord unit in list)
              ListTile(
                key: ValueKey<String>('product-join-group-${unit.stockUnitId}'),
                title: Text(unit.name.isEmpty ? '未命名商品' : unit.name),
                subtitle: Text(
                  '条码 ${unit.barcode} · ${unit.unit} · '
                  '售价 ${formatMoney(unit.price)}',
                ),
                trailing: unit.groupId == null
                    ? TextButton(
                        key: ValueKey<String>(
                          'product-join-group-button-${unit.stockUnitId}',
                        ),
                        onPressed: () => _createAndJoin(context, ref, unit),
                        child: const Text('添加规格'),
                      )
                    : const Chip(label: Text('已关联')),
              ),
          ],
        );
      },
    );
  }

  Future<void> _createAndJoin(
    BuildContext context,
    WidgetRef ref,
    StockUnitRecord other,
  ) async {
    if (!formKey.currentState!.validate()) {
      return;
    }
    try {
      final created = await ref
          .read(productCatalogProvider.notifier)
          .createStockUnit(
            name: nameController.text,
            category: categoryController.text,
            barcode: skuController.text,
            unit: unitController.text,
            price: Money.tryParseYuan(priceController.text.trim())!,
            initialStock: num.tryParse(initialStockController.text.trim()) ?? 0,
          );
      await ref
          .read(stockProvider.notifier)
          .joinStockUnitGroup(
            stockUnitId: created.stockUnitId,
            otherStockUnitId: other.stockUnitId,
          );
      if (context.mounted) {
        Navigator.of(context).pop(created);
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('添加规格失败：$error')));
      }
    }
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
                    trailing: Text(unit.active ? '在售' : '已停用'),
                  ),
              ],
            ),
    );
  }
}
