// J20 拆箱单烟：条 → 盒 实点 10 → 盒 → 支 实点 20 全流程。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
// 覆盖 §5 拆箱单原子事件：库存单位 条/盒/支、可拆配对 条→盒 / 盒→支 →
// 入库 10 条 → 拆箱单 条→盒 实点 10（9 条 / 10 盒）→ 拆箱单 盒→支 实点 20
// （9 盒 / 20 支）→ 拆箱单流水（拆箱单号、时间、商品、源库存单位、目标库存单位、
// 实点 N、操作人、授权人、备注）。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _sku = '6900000000200';
const String _productName = '中华（烟）';
const String _category = '烟';
const String _barcodeTiao = '6900000000201';
const String _barcodeBox = '6900000000202';
const String _barcodeZhi = '6900000000203';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J20 拆箱单烟：条 → 盒 实点 10 → 盒 → 支 实点 20 全流程', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j20');
    late String tiaoId;
    late String boxId;
    late String zhiId;

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('新建商品中华（烟）并建库存单位 条 / 盒 / 支', () async {
      await createProductViaUi(
        tester,
        sku: _sku,
        name: _productName,
        category: _category,
        unit: '条',
        price: '700',
      );
      await openStockUnitPageViaUi(tester, _productName);
      await createStockUnitViaUi(
        tester,
        barcode: _barcodeTiao,
        unit: '条',
        price: '700',
      );
      await createStockUnitViaUi(
        tester,
        barcode: _barcodeBox,
        unit: '盒',
        price: '70',
      );
      await createStockUnitViaUi(
        tester,
        barcode: _barcodeZhi,
        unit: '支',
        price: '3.5',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      final List<LedgerEvent> events = await readLedgerEvents();
      expect(productIdByName(events, _productName), isNotEmpty);
      tiaoId = stockUnitIdByBarcode(events, _barcodeTiao);
      boxId = stockUnitIdByBarcode(events, _barcodeBox);
      zhiId = stockUnitIdByBarcode(events, _barcodeZhi);
      expect(tiaoId, isNotEmpty);
      expect(boxId, isNotEmpty);
      expect(zhiId, isNotEmpty);
    });

    await driver.step('建可拆配对：条 → 盒、盒 → 支', () async {
      await openStockUnitPageViaUi(tester, _productName);
      await addStockUnitPairViaUi(
        tester,
        sourceBarcode: _barcodeTiao,
        sourceUnit: '条',
        targetBarcode: _barcodeBox,
        targetUnit: '盒',
      );
      await addStockUnitPairViaUi(
        tester,
        sourceBarcode: _barcodeBox,
        sourceUnit: '盒',
        targetBarcode: _barcodeZhi,
        targetUnit: '支',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      final List<LedgerEvent> events = await readLedgerEvents();
      expect(
        events.where((LedgerEvent e) => e.type == 'stock.unit.pair.created'),
        hasLength(2),
      );
    });

    await driver.step('入库 10 条 → 库存 10 条', () async {
      await recordStockInboundForStockUnitViaUi(
        tester,
        productName: _productName,
        barcode: _barcodeTiao,
        unit: '条',
        qty: '10',
      );
      await expectStockQuantity(tester, tiaoId, '10 条');

      final List<LedgerEvent> events = await readLedgerEvents();
      final LedgerEvent moved = events.lastWhere(
        (LedgerEvent e) =>
            e.type == 'stock.moved' && e.payload['stock_unit_id'] == tiaoId,
      );
      expect(moved.payload['direction'], 'in');
      expect(moved.payload['qty'], 10);
      expect(moved.payload['delta'], 10);
    });

    await driver.step('拆箱单 条 → 盒 实点 10：条 9 条、盒 10 盒', () async {
      await tapByKey(tester, 'stock-tile-$tiaoId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await recordStockUnpackViaUi(
        tester,
        productName: _productName,
        targetBarcode: _barcodeBox,
        targetUnit: '盒',
        actualQty: '10',
        note: '实点 10 盒',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('stock-detail-quantity')),
            )
            .data,
        '9 条',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectStockQuantity(tester, tiaoId, '9 条');
      await expectStockQuantity(tester, boxId, '10 盒');

      final List<LedgerEvent> events = await readLedgerEvents();
      final List<Map<String, Object?>> unpacked = stockUnpackedPayloads(events);
      expect(unpacked, hasLength(1));
      final Map<String, Object?> p = unpacked.single;
      expect(p['unpack_id'], isA<String>());
      expect((p['unpack_id']! as String), isNotEmpty);
      expect(p['source_stock_unit_id'], tiaoId);
      expect(p['target_stock_unit_id'], boxId);
      expect(p['actual_qty'], 10);
      expect(p['operator_id'], '店员');
      expect(p['authorized_by'], '店长');
      expect(p['note'], '实点 10 盒');
    });

    await driver.step('拆箱单 盒 → 支 实点 20：盒 9 盒、支 20 支', () async {
      await tapByKey(tester, 'stock-tile-$boxId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await recordStockUnpackViaUi(
        tester,
        productName: _productName,
        targetBarcode: _barcodeZhi,
        targetUnit: '支',
        actualQty: '20',
        note: '实点 20 支',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectStockQuantity(tester, boxId, '9 盒');
      await expectStockQuantity(tester, zhiId, '20 支');

      final List<LedgerEvent> events = await readLedgerEvents();
      expect(stockUnpackedPayloads(events), hasLength(2));
    });

    await driver.step(
      '库存详情拆箱单流水：拆箱单号、时间、商品、源/目标库存单位、实点 N、操作人、授权人、备注',
      () async {
        final List<LedgerEvent> events = await readLedgerEvents();
        final List<Map<String, Object?>> unpacked = stockUnpackedPayloads(
          events,
        );
        final String firstUnpackId = unpacked.first['unpack_id']! as String;

        await tapByKey(tester, 'stock-tile-$tiaoId');
        final Finder card = find.byKey(
          ValueKey<String>('stock-unpack-card-$firstUnpackId'),
        );
        await revealFinder(tester, card);
        expect(card, findsOneWidget);
        expect(find.text('拆箱单号：$firstUnpackId'), findsOneWidget);
        expect(find.text('实点 N：10'), findsOneWidget);
        expect(find.text('操作人：店员'), findsOneWidget);
        expect(find.text('授权人：店长'), findsOneWidget);
        expect(find.text('备注：实点 10 盒'), findsOneWidget);
        expect(find.text('商品：$_productName'), findsOneWidget);
        expect(find.text('源库存单位：$_barcodeTiao · 条'), findsOneWidget);
        expect(find.text('目标库存单位：$_barcodeBox · 盒'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      },
    );
  });
}
