// J22 多单位商品：创建矿泉水（瓶）并新增箱装库存单位。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
// 覆盖 LLM 用户视角 E2E #151 的「建议固化的路径」：商品 Tab → 新建商品（条码
// 6900000000011、矿泉水、单位瓶、初始售价 2、初始库存 24）→ 保存 → 商品详情 →
// 管理规格 → 添加规格（条码 6900000000028、单位箱、售价 48）→ 保存 → 列表出现
// 「条码 6900000000028 · 箱」及「售价 ¥48.00」。
// 初始库存 24 的显示归 #154 单独跟踪，本用例不把初始库存显示断言为通过。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _sku = '6900000000011';
const String _productName = '矿泉水';
const String _barcodeBox = '6900000000028';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J22 多单位商品：创建矿泉水（瓶）并新增箱装库存单位', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j22');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step(
      '商品 Tab 新建商品：条码 6900000000011、矿泉水、单位 瓶、初始售价 2、初始库存 24',
      () async {
        await createProductViaUi(
          tester,
          sku: _sku,
          name: _productName,
          unit: '瓶',
          price: '2',
          initialStockField: '24',
        );
        expect(find.text(_productName), findsOneWidget);

        final List<LedgerEvent> events = await readLedgerEvents();
        final LedgerEvent moved = events.lastWhere(
          (LedgerEvent e) => e.type == 'stock.moved' && e.payload['qty'] == 24,
        );
        expect(moved.payload['direction'], 'in');
        expect(moved.payload['reason'], '期初库存');
      },
    );

    await driver.step(
      '商品详情 → 管理规格 → 添加规格（条码 6900000000028、单位 箱、售价 48）',
      () async {
        await tapByText(tester, _productName);
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('product-stock-units-manage')),
        );
        expect(find.text('管理规格'), findsOneWidget);
        await tapByKey(tester, 'product-stock-units-manage');
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('stock-unit-add-button')),
        );
        expect(find.text('添加规格'), findsWidgets);
        await createStockUnitViaUi(
          tester,
          barcode: _barcodeBox,
          unit: '箱',
          price: '48',
        );
      },
    );

    await driver.step('规格列表断言「条码 6900000000028 · 箱」与「售价 ¥48.00」', () async {
      expect(find.text('条码 $_barcodeBox · 箱'), findsOneWidget);
      expect(find.text('售价 ¥48.00'), findsOneWidget);

      final List<LedgerEvent> events = await readLedgerEvents();
      final String boxId = stockUnitIdByBarcode(events, _barcodeBox);
      final Finder card = find.byKey(
        ValueKey<String>('stock-unit-card-$boxId'),
      );
      await revealFinder(tester, card);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('条码 $_barcodeBox · 箱')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('售价 ¥48.00')),
        findsOneWidget,
      );

      final LedgerEvent created = events.lastWhere(
        (LedgerEvent e) =>
            e.type == 'stock.unit.created' &&
            e.payload['barcode'] == _barcodeBox,
      );
      expect(created.payload['unit'], '箱');
      expect(created.payload['price_cents'], 4800);
    });
  });
}
