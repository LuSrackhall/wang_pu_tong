import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../platform/hardware_providers.dart';
import '../../platform/hardware_settings.dart';
import '../../platform/pos_hardware.dart';
import '../products/product_editor_page.dart';
import '../products/product_formatters.dart';
import '../returns/returns_page.dart';
import '../scanner/barcode_scan_capability.dart';
import '../scanner/barcode_scan_dialog.dart';
import '../scanner/barcode_scan_subscription.dart';
import '../shifts/application/shift_controller.dart';
import '../shifts/widgets/shift_bar.dart';
import '../stock/stock_formatters.dart';
import 'application/checkout_controller.dart';
import 'data/checkout_repository.dart';
import 'data/checkout_repository_provider.dart';
import 'domain/checkout_models.dart';
import 'widgets/checkout_success_panel.dart';
import 'widgets/payment_dialog.dart';
import 'widgets/price_override_dialog.dart';
import 'widgets/receipt_dialog.dart';

/// 收银首页：扫码/手输条码、购物车、挂单取单与结账。
class CheckoutPage extends ConsumerStatefulWidget {
  const CheckoutPage({super.key, this.barcodeScanBuilder});

  final BarcodeScanWidgetBuilder? barcodeScanBuilder;

  @override
  ConsumerState<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends ConsumerState<CheckoutPage> {
  final TextEditingController _barcodeController = TextEditingController();
  final FocusNode _barcodeFocusNode = FocusNode();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  bool _scannerOpen = false;
  bool _busy = false;
  bool _quickAddInFlight = false;
  CommitSaleResult? _lastCheckoutResult;

  late final BarcodeScanSubscription _scanSubscription;
  String? _scannerError;
  String? _lastDisplaySignature;

  bool get _cameraScanSupported =>
      ref.watch(barcodeScanCapabilityProvider) == BarcodeScanCapability.camera;

  @override
  void initState() {
    super.initState();
    _scanSubscription = BarcodeScanSubscription(
      onScan: _handleHardwareScan,
      onErrorChanged: (String? error) {
        if (mounted) {
          setState(() => _scannerError = error);
        }
      },
    );
    _scanSubscription.bind(ref.read(posHardwareProvider));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      if (_scannerOpen) {
        setState(() => _scannerOpen = false);
      }
      setState(() => _lastCheckoutResult = null);
    }
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _barcodeFocusNode.dispose();
    unawaited(_scanSubscription.dispose());
    super.dispose();
  }

  void _handleHardwareScan(ScanEvent event) {
    if (!mounted || _barcodeFocusNode.hasFocus) {
      return;
    }
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    unawaited(_addScanned(event.code));
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<CheckoutState> checkout = ref.watch(
      checkoutControllerProvider,
    );
    ref.listen<PosHardware>(posHardwareProvider, (
      PosHardware? previous,
      PosHardware next,
    ) {
      _scanSubscription.bind(next);
    });
    ref.listen<AsyncValue<CheckoutState>>(checkoutControllerProvider, (
      AsyncValue<CheckoutState>? previous,
      AsyncValue<CheckoutState> next,
    ) {
      final CheckoutState? state = next.value;
      if (state != null) {
        unawaited(_pushCustomerDisplay(state));
      }
    });

    // AppShell 的外层 Scaffold 是嵌套 Scaffold 的根，ScaffoldMessenger 只把
    // SnackBar 投给根 Scaffold；套一层本页 ScaffoldMessenger 才能按本页
    // bottomNavigationBar 定位。
    return ScaffoldMessenger(
      key: _scaffoldMessengerKey,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('收银'),
          actions: <Widget>[
            IconButton(
              key: const ValueKey<String>('checkout-returns'),
              tooltip: '退货与冲正',
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const ReturnsPage()),
              ),
              icon: const Icon(Icons.assignment_return),
            ),
            IconButton(
              key: const ValueKey<String>('checkout-refresh'),
              tooltip: '刷新',
              onPressed: () => ref.invalidate(checkoutControllerProvider),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: checkout.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object error, StackTrace stackTrace) => _CheckoutErrorView(
            message: '$error',
            onRetry: () {
              ref.invalidate(checkoutRepositoryProvider);
              ref.invalidate(checkoutControllerProvider);
            },
          ),
          data: _buildBody,
        ),
        // 底部摘要与结账按钮放在 bottomNavigationBar 槽位：SnackBar 会排在它之上，不会遮住结账按钮。
        bottomNavigationBar: checkout.value == null
            ? null
            : _buildBottomBar(checkout.value!),
      ),
    );
  }

  Widget _buildBody(CheckoutState state) {
    return CustomScrollView(
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CheckoutShiftBar(),
              const _CheckoutOfflineBanner(),
              if (_lastCheckoutResult != null && state.cart.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: CheckoutSuccessPanel(
                    commit: _lastCheckoutResult!,
                    onViewReceipt: () => unawaited(
                      showCheckoutReceiptDialog(
                        context,
                        _lastCheckoutResult!.receipt,
                      ),
                    ),
                    onDismiss: () => setState(() => _lastCheckoutResult = null),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const ValueKey<String>('checkout-barcode-field'),
                        controller: _barcodeController,
                        focusNode: _barcodeFocusNode,
                        decoration: const InputDecoration(
                          labelText: '扫码或输入条码',
                          prefixIcon: Icon(Icons.qr_code),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => unawaited(_submitBarcode()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      key: const ValueKey<String>('checkout-barcode-add'),
                      tooltip: '加入购物车',
                      onPressed: _busy
                          ? null
                          : () => unawaited(_submitBarcode()),
                      icon: const Icon(Icons.add_shopping_cart),
                    ),
                    if (_cameraScanSupported) ...<Widget>[
                      const SizedBox(width: 4),
                      IconButton.filledTonal(
                        key: const ValueKey<String>('checkout-scan-toggle'),
                        tooltip: _scannerOpen ? '关闭扫码' : '打开扫码',
                        onPressed: () {
                          setState(() => _scannerOpen = !_scannerOpen);
                        },
                        icon: Icon(
                          _scannerOpen ? Icons.close : Icons.qr_code_scanner,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_scannerError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Card(
                    key: const ValueKey<String>('checkout-scanner-error'),
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: <Widget>[
                          const Icon(Icons.warning_amber_rounded),
                          const SizedBox(width: 8),
                          Expanded(child: Text('扫码枪不可用：$_scannerError')),
                          TextButton(
                            key: const ValueKey<String>(
                              'checkout-scanner-retry',
                            ),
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
              if (_scannerOpen) _buildScannerArea(),
              if (state.cart.isEmpty)
                _CheckoutEmptyView(onNewProduct: _openNewProductFromEmptyCart),
            ],
          ),
        ),
        if (!state.cart.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            sliver: SliverList.builder(
              itemCount: state.cart.lines.length,
              itemBuilder: (BuildContext context, int index) {
                return _buildLine(state.cart.lines[index], state);
              },
            ),
          ),
      ],
    );
  }

  Widget _buildBottomBar(CheckoutState state) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[_buildSummary(state.cart), _buildActions(state)],
    );
  }

  Widget _buildScannerArea() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 200,
          child:
              widget.barcodeScanBuilder?.call(context, _handleDetection) ??
              BarcodeScanView(
                formats: const <BarcodeFormat>[
                  BarcodeFormat.ean13,
                  BarcodeFormat.qrCode,
                ],
                detectionSpeed: DetectionSpeed.noDuplicates,
                onScan: _handleDetection,
              ),
        ),
      ),
    );
  }

  Widget _buildLine(CheckoutLine line, CheckoutState state) {
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Card(
      key: ValueKey<String>('checkout-line-${line.productId}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(line.displayName, style: textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text('SKU ${line.sku}', style: textTheme.bodySmall),
                  if (state.isStockShort(line))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '库存不足：当前库存 '
                        '${formatQuantity(state.stockByProduct[line.productId]!)} 件，'
                        '本单 ${formatQuantity(line.effectiveLeafQty)} 件',
                        key: ValueKey<String>(
                          'checkout-stock-warning-${line.productId}',
                        ),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      if (line.priceOverridden) ...<Widget>[
                        Text(
                          formatMoney(line.originalPrice!),
                          style: textTheme.bodySmall?.copyWith(
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        formatMoney(line.unitPrice),
                        style: textTheme.bodyMedium,
                      ),
                      if (line.priceOverridden)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            '授权：${line.priceOverriddenBy}',
                            style: textTheme.bodySmall,
                          ),
                        ),
                      IconButton(
                        key: ValueKey<String>(
                          'checkout-price-${line.productId}',
                        ),
                        tooltip: '本单优惠价',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy
                            ? null
                            : () => unawaited(_overridePrice(line)),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                      ),
                      IconButton(
                        key: ValueKey<String>(
                          'checkout-remove-${line.productId}',
                        ),
                        tooltip: '移除',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                _run(
                                  () => controller.removeLine(
                                    line.productId,
                                    formId: line.formId,
                                  ),
                                ),
                              ),
                        icon: const Icon(Icons.delete_outline, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    IconButton(
                      key: ValueKey<String>(
                        'checkout-qty-minus-${line.productId}',
                      ),
                      tooltip: '减少数量',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _run(
                                () => controller.setQty(
                                  line.productId,
                                  line.qty - 1,
                                  formId: line.formId,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text(
                      '${line.qty}',
                      key: ValueKey<String>('checkout-qty-${line.productId}'),
                      style: textTheme.titleMedium,
                    ),
                    IconButton(
                      key: ValueKey<String>(
                        'checkout-qty-plus-${line.productId}',
                      ),
                      tooltip: '增加数量',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _run(
                                () => controller.setQty(
                                  line.productId,
                                  line.qty + 1,
                                  formId: line.formId,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                Text(
                  formatMoney(line.total),
                  key: ValueKey<String>(
                    'checkout-line-total-${line.productId}',
                  ),
                  style: textTheme.titleMedium,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary(CartDraft cart) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: <Widget>[
          Text(
            '共 ${cart.totalQty} 件',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const Spacer(),
          Text('合计 ', style: Theme.of(context).textTheme.titleMedium),
          Text(
            formatMoney(cart.total),
            key: const ValueKey<String>('checkout-total'),
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(CheckoutState state) {
    final bool hasLines = state.cart.lines.isNotEmpty;
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                OutlinedButton(
                  key: const ValueKey<String>('checkout-hold'),
                  onPressed: hasLines && !_busy
                      ? () => unawaited(_hold(state.cart))
                      : null,
                  child: const Text('挂单'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey<String>('checkout-retrieve'),
                  onPressed: _busy ? null : () => unawaited(_retrieve(state)),
                  child: Text('取单 (${state.heldOrders.length})'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey<String>('checkout-clear'),
                  onPressed: hasLines && !_busy
                      ? () => unawaited(_run(controller.clear))
                      : null,
                  child: const Text('清空'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('checkout-pay'),
                onPressed: hasLines && !_busy
                    ? () => unawaited(_checkout(state))
                    : null,
                child: Text('结账 ${formatMoney(state.cart.total)}'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submitBarcode() async {
    final String code = _barcodeController.text.trim();
    if (code.isEmpty) {
      return;
    }
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(() async {
      final AddProductOutcome outcome = await controller.addByBarcode(code);
      switch (outcome) {
        case AddProductOutcome.added:
          _barcodeController.clear();
        case AddProductOutcome.notFound:
          _handleNotFound(code);
          return;
        case AddProductOutcome.inactive:
          throw CheckoutException('商品 $code 已停用');
        case AddProductOutcome.multipleCandidates:
          await _handleMultipleCandidates(code);
          return;
      }
    });
  }

  /// 条码命中多个包装形态候选：全列出来让收银员手工选，绝不静默选第一个。
  Future<void> _handleMultipleCandidates(String code) async {
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    final List<CheckoutBarcodeCandidate> candidates = await controller
        .barcodeCandidates(code);
    if (!mounted || candidates.isEmpty) {
      return;
    }
    final CheckoutBarcodeCandidate? selected =
        await showDialog<CheckoutBarcodeCandidate>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            title: const Text('条码对应多个包装形态，请选择'),
            content: SizedBox(
              width: 420,
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final CheckoutBarcodeCandidate candidate in candidates)
                    ListTile(
                      key: ValueKey<String>(
                        'checkout-barcode-candidate-${candidate.form.formId}',
                      ),
                      title: Text(candidate.displayName),
                      subtitle: Text('条码 $code'),
                      onTap: () => Navigator.of(dialogContext).pop(candidate),
                    ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
            ],
          ),
        );
    if (selected == null || !mounted) {
      return;
    }
    await _run(() => controller.addForm(selected.product, selected.form));
  }

  void _handleNotFound(String code) {
    final String normalized = code.trim();
    if (normalized.isEmpty) {
      return;
    }
    _scaffoldMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Semantics(
            label: '未找到条码 $normalized 对应的商品',
            excludeSemantics: true,
            child: Text('未找到条码 $normalized 对应的商品'),
          ),
          action: SnackBarAction(
            key: const ValueKey<String>('checkout-quick-add-action'),
            label: '快捷添加商品',
            onPressed: () => unawaited(_openQuickAddProduct(normalized)),
          ),
        ),
      );
  }

  Future<void> _openNewProductFromEmptyCart() async {
    final ProductRecord? created = await Navigator.of(context)
        .push<ProductRecord>(
          MaterialPageRoute<ProductRecord>(
            builder: (_) => const ProductEditorPage(),
          ),
        );
    if (created == null || !mounted) {
      return;
    }
    await _run(
      () => ref.read(checkoutControllerProvider.notifier).addProduct(created),
      successMessage: '已添加商品：${created.name}',
    );
  }

  Future<void> _openQuickAddProduct(String code) async {
    if (_quickAddInFlight) {
      return;
    }
    _quickAddInFlight = true;
    try {
      final ProductRecord? created = await Navigator.of(context)
          .push<ProductRecord>(
            MaterialPageRoute<ProductRecord>(
              builder: (_) => ProductEditorPage(initialSku: code.trim()),
            ),
          );
      if (!mounted) {
        return;
      }
      if (created == null) {
        _barcodeController.clear();
        return;
      }
      await _run(
        () => ref.read(checkoutControllerProvider.notifier).addProduct(created),
        successMessage: '已添加商品：${created.name}',
      );
      if (!mounted) {
        return;
      }
      _barcodeController.clear();
      setState(() => _scannerOpen = false);
      _barcodeFocusNode.requestFocus();
    } finally {
      _quickAddInFlight = false;
    }
  }

  void _handleDetection(BarcodeScanResult result) {
    if (_busy) {
      return;
    }
    unawaited(_addScanned(result.rawValue));
  }

  Future<void> _addScanned(String code) async {
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(() async {
      final AddProductOutcome outcome = await controller.addByBarcode(code);
      if (outcome == AddProductOutcome.added) {
        if (mounted) {
          setState(() => _scannerOpen = false);
        }
        return;
      }
      if (outcome == AddProductOutcome.notFound) {
        _handleNotFound(code);
        return;
      }
      if (outcome == AddProductOutcome.multipleCandidates) {
        await _handleMultipleCandidates(code);
        return;
      }
      throw CheckoutException('商品 $code 已停用');
    });
  }

  Future<void> _overridePrice(CheckoutLine line) async {
    final CheckoutRepository repository = await ref.read(
      checkoutRepositoryProvider.future,
    );
    if (!mounted) {
      return;
    }
    final PriceOverrideRequest? request = await showCheckoutPriceDialog(
      context,
      line: line,
      verifyManagerPin: repository.verifyManagerPin,
    );
    if (request == null || !mounted) {
      return;
    }
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(
      () => controller.overridePrice(
        productId: line.productId,
        formId: line.formId,
        newPrice: request.newPrice,
        operatorId: request.operatorId,
        authorizationCode: request.authorizationCode,
      ),
      successMessage: '本单优惠价已生效',
    );
  }

  Future<void> _hold(CartDraft cart) async {
    if (cart.isEmpty) {
      _showMessage('购物车为空，无法挂单', error: true);
      return;
    }
    final String? note = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => const _HoldOrderDialog(),
    );
    if (note == null || !mounted) {
      return;
    }
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(() => controller.hold(note: note), successMessage: '已挂单');
  }

  Future<void> _retrieve(CheckoutState snapshot) async {
    final List<CartDraft> drafts = snapshot.heldOrders;
    if (drafts.isEmpty) {
      _showMessage('暂无挂单', error: true);
      return;
    }
    final String? selected = await showModalBottomSheet<String>(
      context: context,
      builder: (BuildContext sheetContext) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Text('挂单列表', style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 8),
              for (final CartDraft draft in drafts)
                ListTile(
                  key: ValueKey<String>('checkout-held-${draft.draftId}'),
                  leading: const Icon(Icons.pause_circle_outline),
                  title: Text(draft.note.isEmpty ? '未命名挂单' : draft.note),
                  subtitle: Text(
                    '${formatDateTime(draft.updatedAt)} · '
                    '${draft.lines.length} 种商品 · ${formatMoney(draft.total)}',
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(draft.draftId),
                ),
            ],
          ),
        );
      },
    );
    if (selected == null || !mounted) {
      return;
    }
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(() => controller.retrieve(selected), successMessage: '已取单');
  }

  Future<void> _checkout(CheckoutState snapshot) async {
    if (snapshot.cart.isEmpty) {
      _showMessage('购物车为空，无法结账', error: true);
      return;
    }
    final ShiftRecord? shift = await ref.read(currentShiftProvider.future);
    if (!mounted) {
      return;
    }
    final PaymentDialogResult? result = await showCheckoutPaymentDialog(
      context,
      total: snapshot.cart.total,
      operatorId: shift?.operatorId,
    );
    if (result == null || !mounted) {
      return;
    }
    final CheckoutController controller = ref.read(
      checkoutControllerProvider.notifier,
    );
    await _run(() async {
      final CommitSaleResult commit = await controller.checkout(
        operatorId: result.operatorId,
        payments: result.payments,
      );
      if (mounted) {
        setState(() => _lastCheckoutResult = commit);
      }
      _showMessage(
        commit.duplicate
            ? '该收银单已提交过，未重复计账'
            : '结账成功：${formatMoney(commit.receipt.total)}',
      );
      await _applyHardwareAfterCheckout(commit, result.payments);
    });
  }

  /// 结账后的外设动作：自动打印小票、现金支付开钱箱。
  ///
  /// 外设失败不影响已经完成的结账，只提示用户。
  Future<void> _applyHardwareAfterCheckout(
    CommitSaleResult commit,
    List<CheckoutPayment> payments,
  ) async {
    final HardwareSettings settings = ref.read(hardwareSettingsProvider);
    final PosHardware hardware = ref.read(posHardwareProvider);
    final bool hasPrinter = settings.printerName.trim().isNotEmpty;
    if (settings.autoPrintReceipt && hasPrinter && !commit.duplicate) {
      try {
        await hardware.printer.printReceipt(commit.receipt);
      } catch (error) {
        if (mounted) {
          _showMessage('结账成功，但小票打印失败：$error', error: true);
        }
      }
    }
    final bool paidInCash = payments.any(
      (CheckoutPayment payment) => payment.method == PaymentMethods.cash,
    );
    if (settings.openCashDrawerOnCash && hasPrinter && paidInCash) {
      try {
        await hardware.cashDrawer.open();
      } catch (error) {
        if (mounted) {
          _showMessage('小票已打印，但钱箱打开失败：$error', error: true);
        }
      }
    }
  }

  Future<void> _pushCustomerDisplay(CheckoutState state) async {
    final HardwareSettings settings = ref.read(hardwareSettingsProvider);
    if (settings.customerDisplayMode == CustomerDisplayMode.disabled) {
      return;
    }
    final String signature =
        '${state.cart.lines.length}:${state.cart.total.toStringAsFixed(2)}';
    if (signature == _lastDisplaySignature) {
      return;
    }
    _lastDisplaySignature = signature;
    final PosHardware hardware = ref.read(posHardwareProvider);
    try {
      await hardware.customerDisplay.showLines(<String>[
        '合计 ${formatMoney(state.cart.total)}',
        '商品 ${state.cart.lines.length} 件',
      ]);
    } catch (_) {
      // 客显异常不阻断收银流程。
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && successMessage != null) {
        _showMessage(successMessage);
      }
    } on CheckoutException catch (error) {
      if (mounted) {
        _showMessage(error.message, error: true);
      }
    } on Object catch (error) {
      if (mounted) {
        _showMessage('操作失败：$error', error: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _showMessage(String message, {bool error = false}) {
    _scaffoldMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        ),
      );
  }
}

class _CheckoutOfflineBanner extends StatelessWidget {
  const _CheckoutOfflineBanner();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Container(
        key: const ValueKey<String>('checkout-offline-banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: <Widget>[
            const Icon(Icons.offline_bolt_outlined, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '离线可用：断网也能正常收银，数据保存在本机账本；'
                '网络恢复后到「设置 → 同步状态」确认同步。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckoutEmptyView extends StatelessWidget {
  const _CheckoutEmptyView({required this.onNewProduct});

  final VoidCallback onNewProduct;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.shopping_cart_outlined, size: 64),
            const SizedBox(height: 16),
            Text('购物车为空', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '扫码或输入条码开始收银；没有商品档案时，'
              '先新建商品，或输入未知条码快捷建档。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              key: const ValueKey<String>('checkout-new-product'),
              onPressed: onNewProduct,
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('新建商品'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckoutErrorView extends StatelessWidget {
  const _CheckoutErrorView({required this.message, required this.onRetry});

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
            Text('收银数据加载失败', style: Theme.of(context).textTheme.titleLarge),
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

class _HoldOrderDialog extends StatefulWidget {
  const _HoldOrderDialog();

  @override
  State<_HoldOrderDialog> createState() => _HoldOrderDialogState();
}

class _HoldOrderDialogState extends State<_HoldOrderDialog> {
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('挂单'),
      content: TextField(
        key: const ValueKey<String>('checkout-hold-note'),
        controller: _noteController,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '挂单备注（可选）',
          hintText: '例如：顾客A、篮子2',
          border: OutlineInputBorder(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('checkout-hold-confirm'),
          onPressed: () =>
              Navigator.of(context).pop(_noteController.text.trim()),
          child: const Text('确认挂单'),
        ),
      ],
    );
  }
}
