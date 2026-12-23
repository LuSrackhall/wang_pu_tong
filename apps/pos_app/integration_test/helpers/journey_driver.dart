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

/// 建品：在商品页走 UI 新建商品（商品名称、条码、单位、售价），
/// 保存后自动建同条码同单位的规格；[initialStock] 非空时再走库存入库录入期初库存；
/// [initialStockField] 非空时在「高级选项」的「初始库存（可选）」字段填数。
Future<void> createProductViaUi(
  WidgetTester tester, {
  required String sku,
  required String name,
  String category = '',
  String unit = '件',
  required String price,
  String initialStock = '',
  String initialStockField = '',
}) async {
  await tapByKey(tester, 'nav-products');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-create-fab')),
  );
  await tapByKey(tester, 'product-create-fab');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-sku-field')),
  );
  await enterTextByKey(tester, 'product-name-field', name);
  await enterTextByKey(tester, 'product-sku-field', sku);
  await enterTextByKey(tester, 'product-unit-field', unit);
  await enterTextByKey(tester, 'product-price-field', price);
  if (category.isNotEmpty || initialStockField.isNotEmpty) {
    await tapByKey(tester, 'product-advanced-options');
    if (category.isNotEmpty) {
      await enterTextByKey(tester, 'product-category-field', category);
    }
    if (initialStockField.isNotEmpty) {
      await enterTextByKey(
        tester,
        'product-initial-stock-field',
        initialStockField,
      );
    }
  }
  await tapByKey(tester, 'product-save-button');
  await pumpUntilVisible(tester, find.text(name));

  if (initialStock.isNotEmpty) {
    await recordStockInboundForStockUnitViaUi(
      tester,
      productName: name,
      barcode: sku,
      unit: unit,
      qty: initialStock,
    );
  }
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

/// 按条码找 stock.unit.created 的 stock_unit_id。
String stockUnitIdByBarcode(List<LedgerEvent> events, String barcode) {
  for (final LedgerEvent event in events) {
    if (event.type == 'stock.unit.created' &&
        event.payload['barcode'] == barcode) {
      return event.payload['stock_unit_id']! as String;
    }
  }
  throw StateError('未找到规格：$barcode');
}

/// 全部 stock.unpacked 事件 payload（按事件顺序）。
List<Map<String, Object?>> stockUnpackedPayloads(List<LedgerEvent> events) {
  return <Map<String, Object?>>[
    for (final LedgerEvent event in events)
      if (event.type == 'stock.unpacked')
        Map<String, Object?>.from(event.payload),
  ];
}

/// 规格下拉选项的显示文本（规格管理页与库存变动页共用）。
String stockUnitOptionLabel(String productName, String barcode, String unit) =>
    '$productName（条码 $barcode · $unit）';

/// 从商品列表进入某商品的规格管理页。
Future<void> openStockUnitPageViaUi(
  WidgetTester tester,
  String productName,
) async {
  await tapByText(tester, productName);
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-stock-units-manage')),
  );
  await tapByKey(tester, 'product-stock-units-manage');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unit-add-button')),
  );
}

/// 在规格管理页新增一个规格（规格 = 条码 + 单位 + 独立售价）。
Future<void> createStockUnitViaUi(
  WidgetTester tester, {
  required String barcode,
  required String unit,
  required String price,
}) async {
  await tapByKey(tester, 'stock-unit-add-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unit-barcode-field')),
  );
  await enterTextByKey(tester, 'stock-unit-barcode-field', barcode);
  await enterTextByKey(tester, 'stock-unit-unit-field', unit);
  await enterTextByKey(tester, 'stock-unit-price-field', price);
  await tapByKey(tester, 'stock-unit-save-button');
  await pumpUntilVisible(tester, find.text('条码 $barcode · $unit'));
}

/// 在规格管理页新增拆箱搭配（source → target）。
Future<void> addStockUnitPairViaUi(
  WidgetTester tester, {
  required String sourceBarcode,
  required String sourceUnit,
  required String targetBarcode,
  required String targetUnit,
}) async {
  await tapByKey(tester, 'stock-unit-pair-add-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unit-pair-source-field')),
  );
  await tapByKey(tester, 'stock-unit-pair-source-field');
  await tester.tap(find.text('$sourceBarcode · $sourceUnit').last);
  await tester.pumpAndSettle();
  await tapByKey(tester, 'stock-unit-pair-target-field');
  await tester.tap(find.text('$targetBarcode · $targetUnit').last);
  await tester.pumpAndSettle();
  await tapByKey(tester, 'stock-unit-pair-save-button');
  await pumpUntilVisible(tester, find.text('$sourceUnit → $targetUnit'));
}

/// 库存变动页：在规格下拉里选择指定规格。
Future<void> selectStockUnitInMovement(
  WidgetTester tester, {
  required String productName,
  required String barcode,
  required String unit,
}) async {
  await tapByKey(tester, 'stock-product-field');
  await tester.tap(
    find.text(stockUnitOptionLabel(productName, barcode, unit)).last,
  );
  await tester.pumpAndSettle();
}

/// 库存变动页：按规格入库并提交。
Future<void> recordStockInboundForStockUnitViaUi(
  WidgetTester tester, {
  required String productName,
  required String barcode,
  required String unit,
  required String qty,
  String operatorId = '店员',
}) async {
  await tapByKey(tester, 'nav-inventory');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-movement-fab')),
  );
  await tapByKey(tester, 'stock-movement-fab');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-product-field')),
  );
  await selectStockUnitInMovement(
    tester,
    productName: productName,
    barcode: barcode,
    unit: unit,
  );
  await tapByKey(tester, 'stock-direction-in');
  await enterTextByKey(tester, 'stock-qty-field', qty);
  await enterTextByKey(tester, 'stock-operator-field', operatorId);
  await tapByKey(tester, 'stock-submit-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-movement-fab')),
  );
}

/// 库存详情页：填拆箱单（拆成： → 实点几瓶 → 操作人 / 授权人 / 管理授权码）并确认。
Future<void> recordStockUnpackViaUi(
  WidgetTester tester, {
  required String productName,
  required String targetBarcode,
  required String targetUnit,
  required String actualQty,
  required String note,
  String operatorId = '店员',
  String authorizedBy = '店长',
  String authorizationCode = '8888',
}) async {
  await tapByKey(tester, 'stock-unpack-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unpack-target-field')),
  );
  expect(find.text('从：'), findsOneWidget);
  expect(find.text('拆成：'), findsOneWidget);
  // 顶部提示在 revealFinder 滚到底后出列未构建，先于滚动断言。
  expect(
    find.byKey(const ValueKey<String>('stock-unpack-flow-hint')),
    findsOneWidget,
  );
  await revealFinder(tester, find.text('实点几瓶'));
  expect(find.text('实点几瓶'), findsOneWidget);
  await tapByKey(tester, 'stock-unpack-target-field');
  await tester.tap(find.text('$targetUnit（条码 $targetBarcode）').last);
  await tester.pumpAndSettle();
  await enterTextByKey(tester, 'stock-unpack-actual-qty-field', actualQty);
  await enterTextByKey(tester, 'stock-unpack-note-field', note);
  await enterTextByKey(tester, 'stock-unpack-operator-field', operatorId);
  await enterTextByKey(tester, 'stock-unpack-authorizer-field', authorizedBy);
  await enterTextByKey(tester, 'stock-unpack-pin-field', authorizationCode);
  await tapByKey(tester, 'stock-unpack-submit-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unpack-button')),
  );
}

/// 断言库存页某规格的当前库存文本（如「10 条」）。
Future<void> expectStockQuantity(
  WidgetTester tester,
  String stockUnitId,
  String expected,
) async {
  final Finder finder = find.byKey(
    ValueKey<String>('stock-quantity-$stockUnitId'),
  );
  await revealFinder(tester, finder);
  expect(tester.widget<Text>(finder).data, expected);
}
