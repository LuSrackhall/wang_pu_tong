// 固定 E2E 的跨旅程复用步骤：建店、建品、收银、断言金额。
//
// 所有步骤都走真实 App UI 与真实 SQLite 账本，不 override 任何 provider；
// 每步截图落到 E2E_ARTIFACT_DIR/screenshots/<journey>/<NN>.png。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'e2e_harness.dart';

/// E2E 产物根目录：优先 E2E_ARTIFACT_DIR 环境变量，缺省为 e2e-artifacts。
String e2eArtifactDir() {
  final String fromEnvironment = Platform.environment['E2E_ARTIFACT_DIR'] ?? '';
  if (fromEnvironment.isNotEmpty) {
    return fromEnvironment;
  }
  const String fromDefine = String.fromEnvironment('E2E_ARTIFACT_DIR');
  if (fromDefine.isNotEmpty) {
    return fromDefine;
  }
  return 'e2e-artifacts';
}

/// 截图输出目录。
///
/// Android/iOS 的测试进程跑在设备内，宿主路径不可见、相对路径落在只读的根
/// 文件系统上，写到应用可写目录（Android workflow 用 adb pull 取回）；macOS
/// 的 App 开了 App Sandbox（com.apple.security.app-sandbox），也写不了
/// E2E_ARTIFACT_DIR（Operation not permitted），同样写到应用容器里
/// （e2e-apple-run.sh 从容器目录拷回）；其它桌面端直接写 E2E_ARTIFACT_DIR。
Future<Directory> _screenshotDirectory(String journey) async {
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    final Directory support = await getApplicationSupportDirectory();
    return Directory('${support.path}/e2e-artifacts/screenshots/$journey');
  }
  return Directory('${e2eArtifactDir()}/screenshots/$journey');
}

/// 跨旅程复用的步骤驱动器：管理编号截图与每步的统一收尾。
class JourneyDriver {
  JourneyDriver(this.tester, {required this.journey});

  final WidgetTester tester;

  /// 旅程标识，也是 screenshots 下的子目录名，如 j01 / j03。
  final String journey;

  int _screenshotSequence = 0;
  bool _surfaceConverted = false;

  /// 截当前屏到 `E2E_ARTIFACT_DIR/screenshots/<journey>/<NN>.png`。
  ///
  /// 截图名固定为 `<journey>-<NN>`；Android 首次截图前先做
  /// convertFlutterSurfaceToImage()。截图失败只打印警告，不影响用例结果。
  ///
  /// Android 的 integration_test takeScreenshot 偶发不返回（不抛错，用例
  /// 静默等到 watchdog 的 300s 静默阈值被杀）；单次截图 30s 超时按截图
  /// 失败处理，避免拖垮用例。
  Future<void> screenshot() async {
    _screenshotSequence += 1;
    final String number = _screenshotSequence.toString().padLeft(2, '0');
    try {
      final List<int> bytes = await _captureBytes(
        number,
      ).timeout(const Duration(seconds: 30));
      final Directory directory = await _screenshotDirectory(journey);
      await directory.create(recursive: true);
      await File('${directory.path}/$number.png').writeAsBytes(bytes);
    } on Object catch (error, stackTrace) {
      debugPrint('E2E 截图失败（$journey-$number）：$error\n$stackTrace');
    }
  }

  Future<List<int>> _captureBytes(String number) async {
    if (Platform.isAndroid) {
      final IntegrationTestWidgetsFlutterBinding binding =
          IntegrationTestWidgetsFlutterBinding.instance;
      if (!_surfaceConverted) {
        await binding.convertFlutterSurfaceToImage();
        await tester.pumpAndSettle();
        _surfaceConverted = true;
      } else {
        await tester.pump();
      }
      return binding.takeScreenshot('$journey-$number');
    }
    // Windows/macOS/Linux 桌面端没有 integration_test 的 captureScreenshot 原生
    // 实现（MissingPluginException），改用 Flutter 渲染层的 RepaintBoundary 截图。
    final ui.Image image = await captureImage(
      tester.element(find.byType(MaterialApp).first),
    );
    try {
      final ByteData? png = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (png == null) {
        throw StateError('截图编码失败：toByteData 返回 null');
      }
      return png.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// 执行一步并在成功/失败时都留下本步截图（失败也留）。
  Future<T> step<T>(String name, Future<T> Function() action) async {
    try {
      return await action();
    } finally {
      await screenshot();
    }
  }
}

/// 读设置页「店铺身份」卡片的店铺 ID 文本（去掉 `店铺 ID：` 前缀）。
String storeIdentityValue(WidgetTester tester) {
  final Text value = tester.widget<Text>(
    find.byKey(const ValueKey<String>('store-identity-value')),
  );
  final String text = value.data ?? '';
  expect(text, startsWith('店铺 ID：'));
  return text.substring('店铺 ID：'.length).trim();
}

/// 建店：在设置页的「店铺身份」卡片点「创建店铺」，返回创建后的店铺 ID。
Future<String> createStoreFromSettings(WidgetTester tester) async {
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('store-identity-value')),
  );
  final String before = storeIdentityValue(tester);
  await tapByKey(tester, 'store-identity-create');
  await pumpUntilVisible(tester, find.textContaining('已创建店铺'));
  final String after = storeIdentityValue(tester);
  expect(after, isNot(before));
  expect(isValidEventId(after), isTrue);
  return after;
}

/// 建品时的一个包装形态输入：名称/售价/条码/上级形态索引/相对含量。
class PackagingFormInput {
  const PackagingFormInput({
    required this.name,
    required this.price,
    this.barcode = '',
    this.parentIndex,
    this.qty,
  });

  final String name;
  final String price;
  final String barcode;
  final int? parentIndex;
  final int? qty;
}

/// 建品：在商品页走 UI 新建单形态商品（旧单形态兼容入口：形态名=原单位）。
Future<void> createProductViaUi(
  WidgetTester tester, {
  required String sku,
  required String name,
  String category = '',
  String unit = '件',
  required String price,
  String initialStock = '',
}) async {
  await createProductWithPackagingViaUi(
    tester,
    name: name,
    category: category,
    forms: <PackagingFormInput>[
      PackagingFormInput(name: unit, price: price, barcode: sku),
    ],
    initialStock: initialStock,
  );
}

/// 建品：在商品页走 UI 新建带完整包装形态树的商品。
///
/// 根形态 parentIndex 为 null；下级形态选择上级并填写相对含量（1 上级 = qty 本形态）。
/// [expectedSummary] 非空时断言编辑器里的包装链摘要（如「1 条 = 10 盒 = 200 支」）。
Future<void> createProductWithPackagingViaUi(
  WidgetTester tester, {
  required String name,
  String category = '',
  required List<PackagingFormInput> forms,
  String initialStock = '',
  String? expectedSummary,
}) async {
  await tapByKey(tester, 'nav-products');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-create-fab')),
  );
  await tapByKey(tester, 'product-create-fab');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-name-field')),
  );
  await enterTextByKey(tester, 'product-name-field', name);
  await enterTextByKey(tester, 'product-category-field', category);

  for (var index = 0; index < forms.length; index++) {
    final form = forms[index];
    if (index > 0) {
      await tapByKey(tester, 'packaging-form-add-button');
      await pumpUntilVisible(
        tester,
        find.byKey(ValueKey<String>('packaging-form-name-$index')),
      );
    }
    await enterTextByKey(tester, 'packaging-form-name-$index', form.name);
    await enterTextByKey(tester, 'packaging-form-price-$index', form.price);
    if (form.barcode.isNotEmpty) {
      await enterTextByKey(
        tester,
        'packaging-form-barcode-$index',
        form.barcode,
      );
    }
    final int? parentIndex = form.parentIndex;
    if (parentIndex != null) {
      final String parentName = forms[parentIndex].name;
      await tapByKey(tester, 'packaging-form-parent-$index');
      await tester.tap(find.text(parentName).last);
      await tester.pumpAndSettle();
      await enterTextByKey(tester, 'packaging-form-qty-$index', '${form.qty}');
    }
  }

  if (expectedSummary != null) {
    await pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('packaging-tree-summary')),
    );
    expect(find.text(expectedSummary), findsOneWidget);
  }
  if (initialStock.isNotEmpty) {
    await enterTextByKey(tester, 'product-initial-stock-field', initialStock);
  }
  await tapByKey(tester, 'product-save-button');
  await pumpUntilVisible(tester, find.text(name));
}

/// 读取真实账本 SQLite 里的全部事件（按 HLC 升序），供 E2E 断言事件快照。
Future<List<LedgerEvent>> readLedgerEvents() async {
  final Directory directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/$ledgerDatabaseFileName',
  );
  try {
    final SqliteEventStore store = SqliteEventStore(database);
    return store.eventsByHlc(limit: 5000);
  } finally {
    database.dispose();
  }
}

/// 按商品名称找 product.created 的 product_id。
String productIdByName(List<LedgerEvent> events, String name) {
  for (final LedgerEvent event in events) {
    if (event.type == 'product.created' && event.payload['name'] == name) {
      return event.payload['product_id']! as String;
    }
  }
  throw StateError('未找到商品：$name');
}

/// 按商品找 packaging.form.created 的「形态名 → form_id」映射。
Map<String, String> formIdsByName(
  List<LedgerEvent> events,
  String productId,
) {
  return <String, String>{
    for (final LedgerEvent event in events)
      if (event.type == 'packaging.form.created' &&
          event.payload['product_id'] == productId)
        event.payload['name']! as String: event.payload['form_id']! as String,
  };
}

/// 某商品的 packaging.edge.created 事件 payload 列表（原始创建记录，不随改含量改写）。
List<Map<String, Object?>> packagingEdgePayloads(
  List<LedgerEvent> events,
  String productId,
) {
  final Set<String> formIds = formIdsByName(events, productId).values.toSet();
  return <Map<String, Object?>>[
    for (final LedgerEvent event in events)
      if (event.type == 'packaging.edge.created' &&
          formIds.contains(event.payload['parent_form_id']) &&
          formIds.contains(event.payload['child_form_id']))
        event.payload,
  ];
}

/// 某商品的 barcode.binding.created 事件 payload 列表。
List<Map<String, Object?>> barcodeBindingPayloads(
  List<LedgerEvent> events,
  String productId,
) {
  final Set<String> formIds = formIdsByName(events, productId).values.toSet();
  return <Map<String, Object?>>[
    for (final LedgerEvent event in events)
      if (event.type == 'barcode.binding.created' &&
          formIds.contains(event.payload['form_id']))
        event.payload,
  ];
}

/// 某商品全部 sale.committed 事件里的行 payload（按事件顺序展开）。
List<Map<String, Object?>> saleLinePayloads(List<LedgerEvent> events) {
  return <Map<String, Object?>>[
    for (final LedgerEvent event in events)
      if (event.type == 'sale.committed')
        for (final Object? line in event.payload['lines']! as List<Object?>)
          Map<String, Object?>.from(line! as Map),
  ];
}

/// 某商品全部 stock.moved 事件 payload（按事件顺序）。
List<Map<String, Object?>> stockMovedPayloads(
  List<LedgerEvent> events,
  String productId,
) {
  return <Map<String, Object?>>[
    for (final LedgerEvent event in events)
      if (event.type == 'stock.moved' &&
          event.payload['product_id'] == productId)
        event.payload,
  ];
}

/// 某商品最近一条 stock.moved 事件 payload。
Map<String, Object?> latestStockMoved(
  List<LedgerEvent> events,
  String productId,
) {
  final List<Map<String, Object?>> moved = stockMovedPayloads(
    events,
    productId,
  );
  expect(moved, isNotEmpty, reason: '没有找到 stock.moved 事件');
  return moved.last;
}

/// 最近一笔 sale.committed 的第一行 payload。
Map<String, Object?> latestSaleLine(List<LedgerEvent> events) {
  final List<Map<String, Object?>> lines = saleLinePayloads(events);
  expect(lines, isNotEmpty, reason: '没有找到 sale.committed 行');
  return lines.last;
}

/// 收银：现金结账并等待成功提示，然后关闭成功面板。
Future<void> payCashViaUi(
  WidgetTester tester,
  String expectedTotalText,
) async {
  await tapByKey(tester, 'checkout-pay');
  await pumpUntilVisible(tester, find.text('结账收款'));
  await tapByKey(tester, 'checkout-payment-confirm');
  await pumpUntilVisible(tester, find.text('结账成功：$expectedTotalText'));
  final Finder dismiss = find.byKey(
    const ValueKey<String>('checkout-success-dismiss'),
  );
  if (dismiss.evaluate().isNotEmpty) {
    await tapByKey(tester, 'checkout-success-dismiss');
  }
}

/// 打开库存变动录入页（从底部库存 Tab 的 FAB 进入）。
Future<void> openStockMovementPage(WidgetTester tester) async {
  await tapByKey(tester, 'nav-inventory');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-movement-fab')),
  );
  await tapByKey(tester, 'stock-movement-fab');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-qty-field')),
  );
}

/// 库存变动页选择商品（仅多商品时需手选；单商品会自动选中）。
Future<void> selectStockProductIfNeeded(
  WidgetTester tester,
  String productName,
) async {
  final Finder field = find.byKey(
    const ValueKey<String>('stock-product-field'),
  );
  await revealFinder(tester, field);
  if (find.textContaining(productName).evaluate().isNotEmpty) {
    return;
  }
  await tapByKey(tester, 'stock-product-field');
  await tester.tap(find.textContaining(productName).last);
  await tester.pumpAndSettle();
}

/// 库存变动页选择包装形态（多形态时才会出现形态下拉）。
Future<void> selectStockForm(WidgetTester tester, String formName) async {
  final Finder field = find.byKey(const ValueKey<String>('stock-form-field'));
  await revealFinder(tester, field);
  await tapByKey(tester, 'stock-form-field');
  await tester.tap(find.text(formName).last);
  await tester.pumpAndSettle();
}

/// 入库：按指定包装形态录入数量并提交。
Future<void> recordStockInboundViaUi(
  WidgetTester tester, {
  required String productName,
  required String formName,
  required String qty,
}) async {
  await openStockMovementPage(tester);
  await selectStockProductIfNeeded(tester, productName);
  await selectStockForm(tester, formName);
  await tapByKey(tester, 'stock-direction-in');
  await enterTextByKey(tester, 'stock-qty-field', qty);
  await enterTextByKey(tester, 'stock-operator-field', '店员');
  await tapByKey(tester, 'stock-submit-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-movement-fab')),
  );
}

/// 盘点：多形态混合盘点按「form_id → 实盘数量文本」逐形态录入并提交。
Future<void> recordStocktakeViaUi(
  WidgetTester tester, {
  required String productName,
  required Map<String, String> formIdToQty,
  required String authorizer,
  required String pin,
}) async {
  await openStockMovementPage(tester);
  await selectStockProductIfNeeded(tester, productName);
  await tapByKey(tester, 'stock-direction-adjust');
  await pumpUntilVisible(
    tester,
    findKeyStartingWith('stock-stocktake-qty-'),
  );
  for (final MapEntry<String, String> entry in formIdToQty.entries) {
    await enterTextByKey(
      tester,
      'stock-stocktake-qty-${entry.key}',
      entry.value,
    );
  }
  await enterTextByKey(tester, 'stock-authorizer-field', authorizer);
  await enterTextByKey(tester, 'stock-pin-field', pin);
  await tapByKey(tester, 'stock-submit-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-movement-fab')),
  );
}

/// 断言库存页某商品的当前库存文本（如「1865 支」）。
Future<void> expectStockQuantity(
  WidgetTester tester,
  String productId,
  String expected,
) async {
  final Finder finder = find.byKey(
    ValueKey<String>('stock-quantity-$productId'),
  );
  await revealFinder(tester, finder);
  expect(tester.widget<Text>(finder).data, expected);
}

/// 断言库存页某商品的混合展示文本（如「9 条 3 盒 5 支」）。
Future<void> expectStockBreakdown(
  WidgetTester tester,
  String productId,
  String expected,
) async {
  final Finder finder = find.byKey(
    ValueKey<String>('stock-breakdown-$productId'),
  );
  await revealFinder(tester, finder);
  expect(tester.widget<Text>(finder).data, expected);
}

/// 在商品详情 → 包装形态树里修改指定层级边的含量，并断言更新后的摘要。
Future<void> changeEdgeQtyViaUi(
  WidgetTester tester, {
  required String productName,
  required String edgeId,
  required String newQty,
  required String expectedSummary,
}) async {
  await tapByKey(tester, 'nav-products');
  await pumpUntilVisible(tester, find.text(productName));
  await tapByText(tester, productName);
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('packaging-tree-manage')),
  );
  await tapByKey(tester, 'packaging-tree-manage');
  await pumpUntilVisible(
    tester,
    find.byKey(ValueKey<String>('packaging-edge-edit-$edgeId')),
  );
  await tapByKey(tester, 'packaging-edge-edit-$edgeId');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('packaging-dialog-input')),
  );
  await enterTextByKey(tester, 'packaging-dialog-input', newQty);
  await tapByKey(tester, 'packaging-dialog-confirm');
  await pumpUntilVisible(tester, find.text(expectedSummary));
  expect(find.text(expectedSummary), findsOneWidget);
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
}

/// 打开报表页的「包装形态」标签。
Future<void> openReportsPackagingTab(WidgetTester tester) async {
  await tapByKey(tester, 'nav-reports');
  await pumpUntilVisible(tester, find.text('日结'));
  await tapByKey(tester, 'reports-packaging-tab');
  await pumpUntilVisible(
    tester,
    find.text('按包装形态销售汇总（数量按叶件汇总）'),
  );
}

/// 断言报表「包装形态」标签里的叶件数汇总卡片值。
void expectPackagingLeafQtyMetric(
  WidgetTester tester,
  String metricKey,
  String expected,
) {
  final Finder tile = find.byKey(ValueKey<String>(metricKey));
  expect(tile, findsOneWidget);
  expect(
    find.descendant(of: tile, matching: find.text(expected)),
    findsOneWidget,
  );
}

/// 收银前开班：在收银页顶部班次条点「开班」并提交。
Future<void> openShiftFromCheckout(
  WidgetTester tester, {
  String operatorId = '店员',
  String openingCash = '0',
}) async {
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('shift-open-button')),
  );
  await tapByKey(tester, 'shift-open-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('shift-open-operator')),
  );
  await enterTextByKey(tester, 'shift-open-operator', operatorId);
  await enterTextByKey(tester, 'shift-open-cash', openingCash);
  await tapByKey(tester, 'shift-open-submit');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('shift-current-label')),
  );
}

/// 收银：在收银页按条码把商品加入购物车。
Future<void> addProductToCartByBarcode(
  WidgetTester tester,
  String barcode,
) async {
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('checkout-barcode-field')),
  );
  await enterTextByKey(tester, 'checkout-barcode-field', barcode);
  await tapByKey(tester, 'checkout-barcode-add');
  await pumpUntilVisible(tester, findKeyStartingWith('checkout-line-'));
}

/// 读出当前购物车第一行的 productId（用于拼 `checkout-*-<productId>` key）。
String checkoutLineProductId(WidgetTester tester) {
  final Finder lines = find.byWidgetPredicate((Widget widget) {
    final Key? key = widget.key;
    if (key is! ValueKey<String>) {
      return false;
    }
    final String value = key.value;
    return value.startsWith('checkout-line-') &&
        !value.startsWith('checkout-line-total-');
  });
  expect(lines, findsOneWidget);
  final ValueKey<String> key =
      tester.widget(lines.first).key! as ValueKey<String>;
  return key.value.substring('checkout-line-'.length);
}

/// 断言收银页合计金额文本（formatMoney 格式，如 ¥6.00）。
void expectCheckoutTotal(WidgetTester tester, String expected) {
  final Text total = tester.widget<Text>(
    find.byKey(const ValueKey<String>('checkout-total')),
  );
  expect(total.data, expected);
}
