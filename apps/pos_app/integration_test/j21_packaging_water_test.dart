// J21 拆箱单水：箱 → 瓶 实点 24 → 实点 0 空箱全损 的拆箱单场景。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
// 覆盖 §5 拆箱单原子事件：规格 箱/瓶、拆箱搭配 箱→瓶 → 入库 10 箱 →
// 拆箱单 箱→瓶 实点 24（9 箱 / 24 瓶）→ 拆箱单 箱→瓶 实点 0（空箱全损，必填
// 备注）→ 拆箱单流水与实点 N 逐条可查。
// 另补 #152 测试盲区：新增拆箱搭配门控（库存单位 <2 → =2）、库存 Tab 右上角
// 「拆箱单」入口与当前库存显示、拆箱单操作人/授权人/管理授权码必填校验。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _sku = '8800000000210';
const String _productName = '娃哈哈（水）';
const String _category = '水';
const String _barcodeBox = '8800000000211';
const String _barcodeBottle = '8800000000213';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J21 拆箱单水：箱 → 瓶 实点 24 → 实点 0 空箱全损 全流程', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j21');
    late String boxId;
    late String bottleId;

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('新建商品娃哈哈（水）并建规格 箱 / 瓶', () async {
      await createProductViaUi(
        tester,
        sku: _sku,
        name: _productName,
        category: _category,
        unit: '箱',
        price: '72',
      );
      await openStockUnitPageViaUi(tester, _productName);
      // 门控：库存单位 <2 时「添加拆箱搭配」入口不出现，建到第 2 个后可点。
      expect(
        find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
        findsNothing,
      );
      expect(find.text('还差一个规格，先点「添加规格」'), findsOneWidget);
      await createStockUnitViaUi(
        tester,
        barcode: _barcodeBox,
        unit: '箱',
        price: '72',
      );
      expect(
        find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
            )
            .onPressed,
        isNotNull,
      );
      await createStockUnitViaUi(
        tester,
        barcode: _barcodeBottle,
        unit: '瓶',
        price: '3',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      final List<LedgerEvent> events = await readLedgerEvents();
      boxId = stockUnitIdByBarcode(events, _barcodeBox);
      bottleId = stockUnitIdByBarcode(events, _barcodeBottle);
    });

    await driver.step('添加拆箱搭配：箱 → 瓶', () async {
      await openStockUnitPageViaUi(tester, _productName);
      await addStockUnitPairViaUi(
        tester,
        sourceBarcode: _barcodeBox,
        sourceUnit: '箱',
        targetBarcode: _barcodeBottle,
        targetUnit: '瓶',
      );
      expect(find.text('箱 → 瓶'), findsOneWidget);
      expect(find.text('可拆'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    });

    await driver.step('库存 Tab 右上角「拆箱单」入口：选源箱 → 当前库存：0 箱', () async {
      await tapByKey(tester, 'nav-inventory');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-movement-fab')),
      );
      await tapByKey(tester, 'stock-unpack-entry-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-source-field')),
      );

      await tapByKey(tester, 'stock-unpack-source-field');
      expect(find.text('箱（条码 $_barcodeBox）'), findsWidgets);
      expect(find.text('瓶（条码 $_barcodeBottle）'), findsWidgets);
      await tester.tap(find.text('箱（条码 $_barcodeBox）').last);
      await tester.pumpAndSettle();

      final Text currentQuantity = tester.widget<Text>(
        find.byKey(const ValueKey<String>('stock-unpack-current-quantity')),
      );
      expect(currentQuantity.data, '当前库存：0 箱');

      await tapByKey(tester, 'stock-unpack-target-field');
      expect(find.text('瓶（条码 $_barcodeBottle）'), findsWidgets);
      await tester.tap(find.text('瓶（条码 $_barcodeBottle）').last);
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
    });

    await driver.step('入库 10 箱 → 库存 10 箱', () async {
      await recordStockInboundForStockUnitViaUi(
        tester,
        productName: _productName,
        barcode: _barcodeBox,
        unit: '箱',
        qty: '10',
      );
      await expectStockQuantity(tester, boxId, '10 箱');
    });

    await driver.step('拆箱单必填项：操作人 / 授权人 / 管理授权码 留空被表单校验拦截', () async {
      await tapByKey(tester, 'stock-tile-$boxId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await tapByKey(tester, 'stock-unpack-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-target-field')),
      );
      await tapByKey(tester, 'stock-unpack-target-field');
      await tester.tap(find.text('瓶（条码 $_barcodeBottle）').last);
      await tester.pumpAndSettle();
      await enterTextByKey(tester, 'stock-unpack-actual-qty-field', '1');
      await enterTextByKey(tester, 'stock-unpack-operator-field', '');
      await revealFinder(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-pin-field')),
      );
      await tapByKey(tester, 'stock-unpack-submit-button');
      await revealFinder(tester, find.text('请填写操作人'));
      expect(find.text('请填写操作人'), findsOneWidget);
      expect(find.text('请填写授权人'), findsOneWidget);
      expect(find.text('请填写管理授权码'), findsOneWidget);
      expect(
        (await readLedgerEvents()).where(
          (LedgerEvent e) => e.type == 'stock.unpacked',
        ),
        isEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    });

    await driver.step('拆箱单 箱 → 瓶 实点 24：箱 9 箱、瓶 24 瓶', () async {
      await tapByKey(tester, 'stock-tile-$boxId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await recordStockUnpackViaUi(
        tester,
        productName: _productName,
        targetBarcode: _barcodeBottle,
        targetUnit: '瓶',
        actualQty: '24',
        note: '实点 24 瓶',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectStockQuantity(tester, boxId, '9 箱');
      await expectStockQuantity(tester, bottleId, '24 瓶');
    });

    await driver.step('拆箱单 箱 → 瓶 实点 0 空箱全损：必填备注，箱 8 箱、瓶 24 瓶', () async {
      await tapByKey(tester, 'stock-tile-$boxId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await recordStockUnpackViaUi(
        tester,
        productName: _productName,
        targetBarcode: _barcodeBottle,
        targetUnit: '瓶',
        actualQty: '0',
        note: '空箱全损',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectStockQuantity(tester, boxId, '8 箱');
      await expectStockQuantity(tester, bottleId, '24 瓶');
    });

    await driver.step('拆箱单流水 2 条且实点 N / 备注 / 操作人 / 授权人可查', () async {
      final List<LedgerEvent> events = await readLedgerEvents();
      final List<Map<String, Object?>> unpacked = stockUnpackedPayloads(events);
      expect(unpacked, hasLength(2));
      expect(unpacked.first['actual_qty'], 24);
      expect(unpacked.last['actual_qty'], 0);
      expect(unpacked.last['note'], '空箱全损');
      for (final Map<String, Object?> payload in unpacked) {
        expect(payload['source_stock_unit_id'], boxId);
        expect(payload['target_stock_unit_id'], bottleId);
        expect(payload['operator_id'], '店员');
        expect(payload['authorized_by'], '店长');
      }
      final String lastUnpackId = unpacked.last['unpack_id']! as String;
      await tapByKey(tester, 'stock-tile-$bottleId');
      final Finder card = find.byKey(
        ValueKey<String>('stock-unpack-card-$lastUnpackId'),
      );
      await revealFinder(tester, card);
      expect(card, findsOneWidget);
      expect(find.text('实点 N：0'), findsOneWidget);
      expect(find.text('备注：空箱全损'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    });
  });
}
