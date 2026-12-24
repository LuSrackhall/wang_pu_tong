// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';

BarcodeScanWidgetBuilder _resultBuilder(BarcodeScanResult result) {
  return (BuildContext context, ValueChanged<BarcodeScanResult> onScan) =>
      TextButton(
        key: const ValueKey<String>('fake-scan-result'),
        onPressed: () => onScan(result),
        child: const Text('模拟扫码'),
      );
}

void _appendHistoricalDuplicate(SqliteEventStore store, String sku) {
  store.appendNew(
    storeId: 'store-test',
    deviceId: 'device-test',
    type: 'stock.unit.created',
    payload: <String, Object?>{
      'product_id': newEventId(),
      'barcode': sku,
      'stock_unit_id': newEventId(),
      'name': '历史重复商品',
      'category': '饮料',
      'unit': '箱',
      'price_cents': 1200,
      'operator_id': 'op-1',
    },
  );
}

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    repository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  Future<void> pumpEditor(
    WidgetTester tester, {
    StockUnitRecord? stockUnit,
    BarcodeScanPlatform platform = const BarcodeScanPlatform(),
    ScannerMode scannerMode = ScannerMode.hidKeyboard,
    BarcodeScanWidgetBuilder? barcodeScanBuilder,
    String? initialSku,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(platform),
          initialHardwareSettingsProvider.overrideWithValue(
            HardwareSettings(scannerMode: scannerMode),
          ),
        ],
        child: MaterialApp(
          home: ProductEditorPage(
            stockUnit: stockUnit,
            barcodeScanBuilder: barcodeScanBuilder,
            initialSku: initialSku,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Android 平台新建与编辑页都显示 SKU 扫码按钮并带 Semantics/tooltip', (
    WidgetTester tester,
  ) async {
    const BarcodeScanPlatform android = BarcodeScanPlatform(isAndroid: true);

    await pumpEditor(tester, platform: android);
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );
    expect(find.byTooltip('扫码输入条码'), findsOneWidget);

    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('扫码输入条码'), findsWidgets);
    semantics.dispose();

    final StockUnitRecord product = repository.createProduct(
      sku: 'SKU-001',
      name: '测试商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(tester, stockUnit: product, platform: android);
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );
  });

  testWidgets('无扫码能力平台不显示 SKU 扫码按钮', (WidgetTester tester) async {
    await pumpEditor(tester);

    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsNothing,
    );
  });

  testWidgets('Windows 扫码枪能力显示 SKU 扫码按钮，disabled 时隐藏', (
    WidgetTester tester,
  ) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      scannerMode: ScannerMode.hidKeyboard,
    );
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );

    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      scannerMode: ScannerMode.disabled,
    );
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsNothing,
    );
  });

  testWidgets('扫码结果 rawValue.trim() 整字段覆盖 SKU，其它字段不变', (
    WidgetTester tester,
  ) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '  6901234567892  ',
          format: BarcodeFormat.ean13,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '旧SKU',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '原商品名',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, '6901234567892');
    expect(
      skuField.controller!.selection,
      const TextSelection.collapsed(offset: 13),
    );
    final TextFormField nameField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-name-field')),
    );
    expect(nameField.controller!.text, '原商品名');
  });

  testWidgets('不支持的码制提示且不改字段', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: '999', format: BarcodeFormat.unknown),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-001');
    expect(find.textContaining('不支持的条码格式'), findsOneWidget);
  });

  testWidgets('空白扫描结果忽略并提示', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: '   ', format: BarcodeFormat.qrCode),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-001');
    expect(find.textContaining('扫描结果为空'), findsOneWidget);
  });

  testWidgets('取消扫码不改字段', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder:
          (BuildContext context, ValueChanged<BarcodeScanResult> onScan) =>
              const Text('扫描控件'),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('barcode-scan-cancel')));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-001');
  });

  testWidgets('手动输入与必填校验路径保持原样', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
    );

    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('请输入条码'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-009',
    );
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-009');
  });

  testWidgets('已存在条码扫码提示「条码已存在：<条码>」并可取消保持原值', (WidgetTester tester) async {
    repository.createProduct(
      sku: 'SKU-1',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'SKU-1', format: BarcodeFormat.ean13),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-OLD',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    expect(find.text('条码已存在：SKU-1'), findsOneWidget);
    expect(find.text('修改'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-OLD');
  });

  testWidgets('已存在 SKU 扫码点「修改」后保留该值', (WidgetTester tester) async {
    repository.createProduct(
      sku: 'SKU-1',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'SKU-1', format: BarcodeFormat.ean13),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-1');
  });

  testWidgets('历史重复条码提示「条码对应多个商品，请手工选择」且不改字段', (WidgetTester tester) async {
    repository.createProduct(
      sku: 'DUP-1',
      name: '重复商品 A',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(10),
    );
    _appendHistoricalDuplicate(store, 'DUP-1');
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'DUP-1', format: BarcodeFormat.ean13),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '原值',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    expect(find.text('条码对应多个商品，请手工选择'), findsOneWidget);
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, '原值');
  });

  testWidgets('编辑页扫描自身当前 SKU 不提示已存在并正常回填', (WidgetTester tester) async {
    final StockUnitRecord product = repository.createProduct(
      sku: 'SKU-9',
      name: '编辑商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(
      tester,
      stockUnit: product,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'SKU-9', format: BarcodeFormat.ean13),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    expect(find.text('条码已存在：SKU-9'), findsNothing);
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, 'SKU-9');
  });

  testWidgets('initialSku 预填后仍可被扫码结果整字段覆盖', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      initialSku: '  6901234567001  ',
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6901234567899',
          format: BarcodeFormat.ean13,
        ),
      ),
    );

    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, '6901234567001');

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    final TextFormField updated = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(updated.controller!.text, '6901234567899');
  });
}
