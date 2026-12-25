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
const String _skuOtherA = '6900000000035';
const String _skuOtherB = '6900000000042';
const String _nameOtherA = '苏打水 500ml';
const String _nameOtherB = '苏打水 整箱';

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

    await driver.step('从商品页直接建两条独立规格，再关联已有规格一次成组', () async {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await createProductViaUi(
        tester,
        sku: _skuOtherA,
        name: _nameOtherA,
        unit: '瓶',
        price: '3',
      );
      await createProductViaUi(
        tester,
        sku: _skuOtherB,
        name: _nameOtherB,
        unit: '箱',
        price: '30',
      );

      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-edit')),
      );
      await tapByKey(tester, 'product-edit');
      await pumpUntilVisible(
        tester,
        find.byKey(
          const ValueKey<String>('product-link-existing-specs-button'),
        ),
      );
      await tapByKey(tester, 'product-link-existing-specs-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
      );
      expect(
        find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
        findsOneWidget,
      );

      final List<LedgerEvent> before = await readLedgerEvents();
      final String bottleId = stockUnitIdByBarcode(before, _sku);
      final String boxId = stockUnitIdByBarcode(before, _barcodeBox);
      final String otherAId = stockUnitIdByBarcode(before, _skuOtherA);
      final String otherBId = stockUnitIdByBarcode(before, _skuOtherB);

      for (final String id in <String>[bottleId, boxId]) {
        expect(
          find.byKey(ValueKey<String>('stock-unit-group-candidate-$id')),
          findsNothing,
        );
      }
      for (final String id in <String>[otherAId, otherBId]) {
        expect(
          find.byKey(ValueKey<String>('stock-unit-group-candidate-$id')),
          findsOneWidget,
        );
      }
      for (final String id in <String>[otherAId, otherBId]) {
        final Finder checkbox = find.byKey(
          ValueKey<String>('stock-unit-group-checkbox-$id'),
        );
        await revealFinder(tester, checkbox);
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
      }
      await tapByKey(tester, 'stock-unit-group-link-confirm');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
      );
      await tester.pumpAndSettle();

      final List<LedgerEvent> joined = (await readLedgerEvents())
          .where((LedgerEvent e) => e.type == 'stock.unit.group.joined')
          .toList();
      expect(joined, hasLength(4));
      final Set<Object?> groupIds = joined
          .map((LedgerEvent e) => e.payload['group_id'])
          .toSet();
      expect(groupIds, hasLength(1));
      expect(
        joined.map((LedgerEvent e) => e.payload['stock_unit_id']).toSet(),
        <Object?>{bottleId, boxId, otherAId, otherBId},
      );
      expect(
        (await readLedgerEvents())
            .where((LedgerEvent e) => e.type == 'stock.unit.pair.created')
            .toList(),
        isEmpty,
      );
    });
  });
}
