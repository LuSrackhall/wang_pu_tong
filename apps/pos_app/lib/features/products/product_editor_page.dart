import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../platform/hardware_providers.dart';
import '../../platform/hardware_settings.dart';
import '../../platform/pos_hardware.dart';
import 'application/product_catalog_controller.dart';
import 'data/product_repository.dart';
import 'data/product_repository_provider.dart';
import 'packaging_tree_page.dart';
import 'product_formatters.dart';
import '../scanner/barcode_scan_capability.dart';
import '../scanner/barcode_scan_dialog.dart';
import '../scanner/barcode_scan_formats.dart';
import '../scanner/barcode_scan_subscription.dart';

/// 商品建档 / 编辑表单。
///
/// 新建商品使用「包装形态」树编辑器：货品 → 包装形态（名称/条码/售价）→
/// PackagingEdge 含量（1 条 = 10 盒、1 盒 = 20 支）。编辑既有商品只改
/// 商品名称与分类，包装形态树在商品详情页的「管理包装形态」里维护。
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

class _PackagingFormDraftState {
  _PackagingFormDraftState({
    String name = '',
    String price = '',
    String barcodes = '',
  }) : nameController = TextEditingController(text: name),
       priceController = TextEditingController(text: price),
       barcodeController = TextEditingController(text: barcodes),
       qtyController = TextEditingController();

  final TextEditingController nameController;
  final TextEditingController priceController;
  final TextEditingController barcodeController;
  final TextEditingController qtyController;
  final FocusNode barcodeFocusNode = FocusNode();
  int? parentIndex;

  void dispose() {
    nameController.dispose();
    priceController.dispose();
    barcodeController.dispose();
    qtyController.dispose();
    barcodeFocusNode.dispose();
  }
}

class _ProductEditorPageState extends ConsumerState<ProductEditorPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final BarcodeScanSubscription _scanSubscription;
  late final TextEditingController _nameController;
  late final TextEditingController _categoryController;
  late final TextEditingController _initialStockController;
  final List<_PackagingFormDraftState> _drafts = <_PackagingFormDraftState>[];
  bool _submitting = false;
  bool _scanArmed = false;
  int? _scanTargetIndex;
  String? _scannerError;

  bool get _isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _nameController = TextEditingController(text: product?.name ?? '');
    _categoryController = TextEditingController(text: product?.category ?? '');
    _initialStockController = TextEditingController();
    _scanSubscription = BarcodeScanSubscription(
      onScan: _handleHardwareScan,
      onErrorChanged: (String? error) {
        if (mounted) {
          setState(() => _scannerError = error);
        }
      },
    );
    if (!_isEditing) {
      _drafts.add(
        _PackagingFormDraftState(barcodes: widget.initialSku?.trim() ?? ''),
      );
      if (ref.read(barcodeScanCapabilityProvider) ==
          BarcodeScanCapability.hardwareScanner) {
        _bindHardwareScanner(ref.read(posHardwareProvider));
      }
    }
  }

  @override
  void dispose() {
    unawaited(_scanSubscription.dispose());
    _nameController.dispose();
    _categoryController.dispose();
    _initialStockController.dispose();
    for (final draft in _drafts) {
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
      if (!_isEditing) {
        _bindHardwareScanner(next);
      }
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
              key: const ValueKey<String>('product-category-field'),
              controller: _categoryController,
              decoration: const InputDecoration(
                labelText: '分类（可选）',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            if (_isEditing)
              _buildEditingPackagingCard()
            else ...<Widget>[
              _buildPackagingSection(scanCapability),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey<String>('product-initial-stock-field'),
                controller: _initialStockController,
                decoration: const InputDecoration(
                  labelText: '初始库存（叶件数，可选）',
                  border: OutlineInputBorder(),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateInitialStock,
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

  Widget _buildEditingPackagingCard() {
    final product = widget.product!;
    final detail = ref.watch(productDetailProvider(product.productId)).value;
    final summary = detail == null
        ? null
        : formatPackagingChain(detail.forms, detail.edges);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('包装形态', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (summary != null) Text(summary),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey<String>('packaging-tree-manage'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      PackagingTreePage(productId: product.productId),
                ),
              ),
              icon: const Icon(Icons.account_tree_outlined),
              label: const Text('管理包装形态'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackagingSection(BarcodeScanCapability scanCapability) {
    final summary = _draftSummary();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '包装形态',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              key: const ValueKey<String>('packaging-form-add-button'),
              onPressed: _addDraft,
              icon: const Icon(Icons.add),
              label: const Text('添加包装形态'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '按包装层级从大到小填写：根形态的「上级形态」选「无」，下级形态选上级并填 1 个上级 = 多少个本形态。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (var index = 0; index < _drafts.length; index++)
          _buildDraftCard(index, scanCapability),
        if (summary != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            summary,
            key: const ValueKey<String>('packaging-tree-summary'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ],
    );
  }

  Widget _buildDraftCard(int index, BarcodeScanCapability scanCapability) {
    final draft = _drafts[index];
    final isLeaf = _drafts.every((other) => other.parentIndex != index);
    return Card(
      key: ValueKey<String>('packaging-form-card-$index'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextFormField(
                    key: ValueKey<String>('packaging-form-name-$index'),
                    controller: draft.nameController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: '形态名称（如 条 / 盒 / 支）',
                      border: const OutlineInputBorder(),
                      suffixText: isLeaf ? '叶' : null,
                    ),
                    validator: (String? value) =>
                        (value == null || value.trim().isEmpty)
                        ? '请输入包装形态名称'
                        : null,
                  ),
                ),
                IconButton(
                  key: ValueKey<String>('packaging-form-remove-$index'),
                  tooltip: '移除包装形态',
                  onPressed: _drafts.length <= 1
                      ? null
                      : () => _removeDraft(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextFormField(
                    key: ValueKey<String>('packaging-form-price-$index'),
                    controller: draft.priceController,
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
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey<String>('packaging-form-barcode-$index'),
                    controller: draft.barcodeController,
                    focusNode: draft.barcodeFocusNode,
                    decoration: InputDecoration(
                      labelText: '条码（多个用逗号分隔）',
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
                                onPressed: () => _beginSkuScan(index),
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '上级形态',
                      border: OutlineInputBorder(),
                    ),
                    child: DropdownButton<int?>(
                      key: ValueKey<String>('packaging-form-parent-$index'),
                      isExpanded: true,
                      value: draft.parentIndex,
                      items: <DropdownMenuItem<int?>>[
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('无（根形态）'),
                        ),
                        for (var other = 0; other < _drafts.length; other++)
                          if (other != index)
                            DropdownMenuItem<int?>(
                              value: other,
                              child: Text(
                                _drafts[other].nameController.text
                                        .trim()
                                        .isEmpty
                                    ? '形态 ${other + 1}'
                                    : _drafts[other].nameController.text.trim(),
                              ),
                            ),
                      ],
                      onChanged: (int? value) {
                        setState(() => draft.parentIndex = value);
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey<String>('packaging-form-qty-$index'),
                    controller: draft.qtyController,
                    enabled: draft.parentIndex != null,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '含量（1 个上级 = ? 个本形态）',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    validator: (String? value) {
                      if (draft.parentIndex == null) {
                        return null;
                      }
                      final qty = int.tryParse(value?.trim() ?? '');
                      if (qty == null || qty < 2) {
                        return '含量须为 ≥2 的整数';
                      }
                      return null;
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _addDraft() {
    setState(() => _drafts.add(_PackagingFormDraftState()));
  }

  void _removeDraft(int index) {
    setState(() {
      final removed = _drafts.removeAt(index);
      removed.dispose();
      for (final draft in _drafts) {
        if (draft.parentIndex == index) {
          draft.parentIndex = null;
        } else if (draft.parentIndex != null && draft.parentIndex! > index) {
          draft.parentIndex = draft.parentIndex! - 1;
        }
      }
      if (_scanTargetIndex == index) {
        _scanArmed = false;
        _scanTargetIndex = null;
      } else if (_scanTargetIndex != null && _scanTargetIndex! > index) {
        _scanTargetIndex = _scanTargetIndex! - 1;
      }
    });
  }

  Future<void> _beginSkuScan(int index) async {
    if (index < 0 || index >= _drafts.length) {
      return;
    }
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
      await _applySkuScan(index, result.rawValue, format: result.format);
      return;
    }
    if (capability == BarcodeScanCapability.hardwareScanner) {
      _scanTargetIndex = index;
      if (_scanArmed) {
        _drafts[index].barcodeFocusNode.requestFocus();
        return;
      }
      setState(() => _scanArmed = true);
      _drafts[index].barcodeFocusNode.requestFocus();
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
    if (!_scanArmed) {
      return;
    }
    final int? targetIndex = _scanTargetIndex;
    if (targetIndex == null ||
        targetIndex < 0 ||
        targetIndex >= _drafts.length) {
      return;
    }
    if (ref.read(hardwareSettingsProvider).scannerMode ==
            ScannerMode.hidKeyboard &&
        _drafts[targetIndex].barcodeFocusNode.hasFocus) {
      return;
    }
    _scanArmed = false;
    _scanTargetIndex = null;
    unawaited(_applySkuScan(targetIndex, event.code));
  }

  Future<void> _applySkuScan(
    int index,
    String rawValue, {
    BarcodeFormat? format,
  }) async {
    if (format != null && !isRetailBarcodeFormat(format)) {
      _showSkuScanMessage('不支持的条码格式：${format.name}');
      return;
    }
    final String value = rawValue.trim();
    if (value.isEmpty) {
      _showSkuScanMessage('扫描结果为空，请重新扫描');
      return;
    }
    if (index < 0 || index >= _drafts.length) {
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
    if (index < 0 || index >= _drafts.length) {
      return;
    }
    final TextEditingController controller = _drafts[index].barcodeController;
    final String current = controller.text.trim();
    final String next;
    if (current.isEmpty) {
      next = value;
    } else {
      final List<String> existing = current
          .split(RegExp('[,，]'))
          .map((String item) => item.trim())
          .where((String item) => item.isNotEmpty)
          .toList();
      if (existing.contains(value)) {
        _showSkuScanMessage('条码已存在：$value');
        return;
      }
      next = '${existing.join(',')},$value';
    }
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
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

  String? _draftSummary() {
    if (_drafts.isEmpty) {
      return null;
    }
    final hasParent = <int>{
      for (var index = 0; index < _drafts.length; index++)
        if (_drafts[index].parentIndex != null) index,
    };
    final roots = <int>[
      for (var index = 0; index < _drafts.length; index++)
        if (!hasParent.contains(index)) index,
    ];
    if (roots.length != 1) {
      return null;
    }
    final parts = <String>[
      '1 ${_draftName(_drafts[roots.single].nameController.text)}',
    ];
    var current = roots.single;
    var count = 1;
    for (var guard = 0; guard < 100; guard++) {
      final children = <int>[
        for (var index = 0; index < _drafts.length; index++)
          if (_drafts[index].parentIndex == current) index,
      ];
      if (children.isEmpty) {
        break;
      }
      if (children.length != 1) {
        return null;
      }
      final qty = int.tryParse(
        _drafts[children.single].qtyController.text.trim(),
      );
      if (qty == null || qty < 2) {
        return null;
      }
      count *= qty;
      parts.add(
        '$count ${_draftName(_drafts[children.single].nameController.text)}',
      );
      current = children.single;
    }
    return parts.join(' = ');
  }

  static String _draftName(String raw) {
    final name = raw.trim();
    return name.isEmpty ? '?' : name;
  }

  String? _validatePrice(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return '请输入初始售价';
    }
    final price = Money.tryParseYuan(text);
    if (price == null) {
      return '请输入有效金额';
    }
    if (price.isNegative) {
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
      final ProductRecord? created;
      if (_isEditing) {
        await controller.updateProductInfo(
          productId: widget.product!.productId,
          name: _nameController.text,
          category: _categoryController.text,
        );
        created = null;
      } else {
        final forms = <PackagingFormDraft>[];
        for (final draft in _drafts) {
          forms.add(
            PackagingFormDraft(
              name: draft.nameController.text.trim(),
              initialPrice: Money.tryParseYuan(
                draft.priceController.text.trim(),
              )!,
              barcodes: draft.barcodeController.text
                  .split(RegExp('[,，]'))
                  .map((String value) => value.trim())
                  .where((String value) => value.isNotEmpty)
                  .toList(growable: false),
              parentIndex: draft.parentIndex,
              qty: int.tryParse(draft.qtyController.text.trim()),
            ),
          );
        }
        created = await controller.createProductWithPackaging(
          name: _nameController.text,
          category: _categoryController.text,
          forms: forms,
          initialStock: num.tryParse(_initialStockController.text.trim()) ?? 0,
        );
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
}
