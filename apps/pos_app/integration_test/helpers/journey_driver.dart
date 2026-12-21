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
import 'package:ledger_core/ledger_core.dart';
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
