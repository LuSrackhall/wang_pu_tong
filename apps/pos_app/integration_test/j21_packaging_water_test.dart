// J21 包装形态水：1 箱 = 12 排 = 6 瓶（1 箱 = 72 瓶）固定 E2E。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
// 覆盖设计 §10.2：入库 10 箱 → 卖 1 瓶 → 卖 2 排 → 卖 1 箱 → 混合盘点 →
// 改 排→瓶 含量后历史不回溯 → 负库存可卖且标红 → 包装形态报表。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _productName = '娃哈哈（水）';
const String _category = '水';
const String _barcodeBox = '8800000000211';
const String _barcodeRow = '8800000000212';
const String _barcodeBottle = '8800000000213';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J21 包装形态水：1 箱 = 12 排 = 6 瓶全流程', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j21');
    late String productId;
    late Map<String, String> formIds;

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('新建商品娃哈哈（水）：箱→排(12)→瓶(6)', () async {
      await createProductWithPackagingViaUi(
        tester,
        name: _productName,
        category: _category,
        expectedSummary: '1 箱 = 12 排 = 72 瓶',
        forms: const <PackagingFormInput>[
          PackagingFormInput(name: '箱', price: '72', barcode: _barcodeBox),
          PackagingFormInput(
            name: '排',
            price: '6',
            barcode: _barcodeRow,
            parentIndex: 0,
            qty: 12,
          ),
          PackagingFormInput(
            name: '瓶',
            price: '1',
            barcode: _barcodeBottle,
            parentIndex: 1,
            qty: 6,
          ),
        ],
      );
      final events = await readLedgerEvents();
      productId = productIdByName(events, _productName);
      formIds = formIdsByName(events, productId);
      expect(formIds.keys.toSet(), <String>{'箱', '排', '瓶'});
      final edges = packagingEdgePayloads(events, productId);
      expect(edges, hasLength(2));
      int edgeQty(String parent, String child) {
        return edges.singleWhere(
              (Map<String, Object?> edge) =>
                  edge['parent_form_id'] == formIds[parent] &&
                  edge['child_form_id'] == formIds[child],
            )['qty']!
            as int;
      }

      expect(edgeQty('箱', '排'), 12);
      expect(edgeQty('排', '瓶'), 6);
      expect(edgeQty('箱', '排') * edgeQty('排', '瓶'), 72);
      final bindings = barcodeBindingPayloads(events, productId);
      expect(bindings, hasLength(3));
      expect(
        bindings.map((Map<String, Object?> b) => b['barcode']).toSet(),
        <String>{_barcodeBox, _barcodeRow, _barcodeBottle},
      );
    });

    await driver.step(
      '入库 10 箱：库存 720 瓶，事件快照 leaf_qty_snapshot=72/leaf_qty=720/delta=+720',
      () async {
        await recordStockInboundViaUi(
          tester,
          productName: _productName,
          formName: '箱',
          qty: '10',
        );
        await expectStockQuantity(tester, productId, '720 瓶');
        await expectStockBreakdown(tester, productId, '10 箱');
        final events = await readLedgerEvents();
        final moved = latestStockMoved(events, productId);
        expect(moved['direction'], 'in');
        expect(moved['qty'], 10);
        expect(moved['form_id'], formIds['箱']);
        expect(moved['form_name_snapshot'], '箱');
        expect(moved['form_path_snapshot'], <String>['箱']);
        expect(moved['leaf_qty_snapshot'], 72);
        expect(moved['leaf_qty'], 720);
        expect(moved['delta'], 720);
      },
    );

    await driver.step(
      '卖 1 瓶：库存 719，sale line 快照 form=瓶/path=[箱,排,瓶]/leaf=1',
      () async {
        await tapByKey(tester, 'nav-checkout');
        await addProductToCartByBarcode(tester, _barcodeBottle);
        expect(find.text('娃哈哈（水）·瓶'), findsOneWidget);
        expectCheckoutTotal(tester, '¥1.00');
        await payCashViaUi(tester, '¥1.00');
        final events = await readLedgerEvents();
        final line = latestSaleLine(events);
        expect(line['product_id'], productId);
        expect(line['form_id'], formIds['瓶']);
        expect(line['form_name_snapshot'], '瓶');
        expect(line['form_path_snapshot'], <String>['箱', '排', '瓶']);
        expect(line['qty'], 1);
        expect(line['unit_price'], 1);
        expect(line['leaf_qty_snapshot'], 1);
        expect(line['leaf_qty'], 1);
        final moved = latestStockMoved(events, productId);
        expect(moved['direction'], 'out');
        expect(moved['delta'], -1);
        expect(moved['form_name_snapshot'], '瓶');
        expect(moved['leaf_qty_snapshot'], 1);
        expect(moved['leaf_qty'], 1);
        await tapByKey(tester, 'nav-inventory');
        await expectStockQuantity(tester, productId, '719 瓶');
        await expectStockBreakdown(tester, productId, '9 箱 11 排 5 瓶');
      },
    );

    await driver.step('卖 2 排：库存 707（−12）', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeRow);
      expect(find.text('娃哈哈（水）·排'), findsOneWidget);
      expectCheckoutTotal(tester, '¥6.00');
      await tapByKey(tester, 'checkout-qty-plus-$productId');
      expectCheckoutTotal(tester, '¥12.00');
      await payCashViaUi(tester, '¥12.00');
      final events = await readLedgerEvents();
      final line = latestSaleLine(events);
      expect(line['form_id'], formIds['排']);
      expect(line['form_name_snapshot'], '排');
      expect(line['form_path_snapshot'], <String>['箱', '排']);
      expect(line['qty'], 2);
      expect(line['unit_price'], 6);
      expect(line['leaf_qty_snapshot'], 6);
      expect(line['leaf_qty'], 12);
      final moved = latestStockMoved(events, productId);
      expect(moved['delta'], -12);
      expect(moved['form_name_snapshot'], '排');
      expect(moved['leaf_qty_snapshot'], 6);
      expect(moved['leaf_qty'], 12);
      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '707 瓶');
      await expectStockBreakdown(tester, productId, '9 箱 9 排 5 瓶');
    });

    await driver.step('卖 1 箱：库存 635（−72），混合展示「8 箱 9 排 5 瓶」', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeBox);
      expect(find.text('娃哈哈（水）·箱'), findsOneWidget);
      expectCheckoutTotal(tester, '¥72.00');
      await payCashViaUi(tester, '¥72.00');
      final events = await readLedgerEvents();
      final line = latestSaleLine(events);
      expect(line['form_id'], formIds['箱']);
      expect(line['form_name_snapshot'], '箱');
      expect(line['form_path_snapshot'], <String>['箱']);
      expect(line['qty'], 1);
      expect(line['unit_price'], 72);
      expect(line['leaf_qty_snapshot'], 72);
      expect(line['leaf_qty'], 72);
      final moved = latestStockMoved(events, productId);
      expect(moved['delta'], -72);
      expect(moved['form_name_snapshot'], '箱');
      expect(moved['leaf_qty_snapshot'], 72);
      expect(moved['leaf_qty'], 72);
      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '635 瓶');
      await expectStockBreakdown(tester, productId, '8 箱 9 排 5 瓶');
    });

    await driver.step('盘点「9 箱 11 排 5 瓶」→ 719（delta +84）', () async {
      await recordStocktakeViaUi(
        tester,
        productName: _productName,
        formIdToQty: <String, String>{
          formIds['箱']!: '9',
          formIds['排']!: '11',
          formIds['瓶']!: '5',
        },
        authorizer: '店长',
        pin: '8888',
      );
      await expectStockQuantity(tester, productId, '719 瓶');
      await expectStockBreakdown(tester, productId, '9 箱 11 排 5 瓶');
      final events = await readLedgerEvents();
      final moved = latestStockMoved(events, productId);
      expect(moved['direction'], 'adjust');
      expect(moved['qty'], 719);
      expect(moved['delta'], 84);
      expect(moved['leaf_qty'], 719);
      expect(moved.containsKey('form_id'), isFalse);
    });

    await driver.step(
      '改 排→瓶 含量 6→3：旧 sale/stock 快照仍 6/12/72，库存 719 不变',
      () async {
        final eventsBefore = await readLedgerEvents();
        final edge = packagingEdgePayloads(eventsBefore, productId).singleWhere(
          (Map<String, Object?> payload) =>
              payload['parent_form_id'] == formIds['排'] &&
              payload['child_form_id'] == formIds['瓶'],
        );
        final String edgeId = edge['edge_id']! as String;
        await changeEdgeQtyViaUi(
          tester,
          productName: _productName,
          edgeId: edgeId,
          newQty: '3',
          expectedSummary: '1 箱 = 12 排 = 36 瓶',
        );

        final events = await readLedgerEvents();
        final updated = events
            .where(
              (event) =>
                  event.type == 'packaging.edge.updated' &&
                  event.payload['edge_id'] == edgeId,
            )
            .toList();
        expect(updated, hasLength(1));
        expect(updated.single.payload['changed_fields'], <Object?>[
          <String, Object?>{'qty': 3},
        ]);
        final createdEdge = packagingEdgePayloads(events, productId)
            .singleWhere(
              (Map<String, Object?> payload) => payload['edge_id'] == edgeId,
            );
        expect(createdEdge['qty'], 6);

        final lines = saleLinePayloads(events);
        final bottleLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '瓶',
        );
        expect(bottleLine['form_path_snapshot'], <String>['箱', '排', '瓶']);
        expect(bottleLine['leaf_qty_snapshot'], 1);
        expect(bottleLine['leaf_qty'], 1);
        final rowLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '排',
        );
        expect(rowLine['form_path_snapshot'], <String>['箱', '排']);
        expect(rowLine['qty'], 2);
        expect(rowLine['leaf_qty_snapshot'], 6);
        expect(rowLine['leaf_qty'], 12);
        final boxLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '箱',
        );
        expect(boxLine['form_path_snapshot'], <String>['箱']);
        expect(boxLine['leaf_qty_snapshot'], 72);
        expect(boxLine['leaf_qty'], 72);

        final inbound = stockMovedPayloads(events, productId).first;
        expect(inbound['form_name_snapshot'], '箱');
        expect(inbound['leaf_qty_snapshot'], 72);
        expect(inbound['leaf_qty'], 720);
        expect(inbound['delta'], 720);

        await tapByKey(tester, 'nav-inventory');
        await tapByKey(tester, 'stock-refresh');
        await expectStockQuantity(tester, productId, '719 瓶');
        await expectStockBreakdown(tester, productId, '19 箱 11 排 2 瓶');
      },
    );

    await driver.step('负库存可卖且标红：盘点为 0 瓶 → 卖 1 瓶 → -1 瓶', () async {
      await recordStocktakeViaUi(
        tester,
        productName: _productName,
        formIdToQty: <String, String>{formIds['瓶']!: '0'},
        authorizer: '店长',
        pin: '8888',
      );
      await expectStockQuantity(tester, productId, '0 瓶');
      final afterZero = await readLedgerEvents();
      final zeroMove = latestStockMoved(afterZero, productId);
      expect(zeroMove['direction'], 'adjust');
      expect(zeroMove['qty'], 0);
      expect(zeroMove['delta'], -719);
      expect(zeroMove['form_id'], formIds['瓶']);
      expect(zeroMove['form_name_snapshot'], '瓶');
      expect(zeroMove['leaf_qty_snapshot'], 1);
      expect(zeroMove['leaf_qty'], 0);

      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeBottle);
      expect(find.text('娃哈哈（水）·瓶'), findsOneWidget);
      final Finder warning = find.byKey(
        ValueKey<String>('checkout-stock-warning-$productId'),
      );
      await revealFinder(tester, warning);
      expect(tester.widget<Text>(warning).data, '库存不足：当前库存 0 件，本单 1 件');
      await payCashViaUi(tester, '¥1.00');
      final afterNegative = await readLedgerEvents();
      final negativeLine = latestSaleLine(afterNegative);
      expect(negativeLine['form_name_snapshot'], '瓶');
      expect(negativeLine['leaf_qty_snapshot'], 1);
      expect(negativeLine['leaf_qty'], 1);
      final negativeMove = latestStockMoved(afterNegative, productId);
      expect(negativeMove['direction'], 'out');
      expect(negativeMove['delta'], -1);
      expect(negativeMove['leaf_qty'], 1);

      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '-1 瓶');
      expect(
        find.byKey(ValueKey<String>('stock-negative-label-$productId')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('stock-negative-icon-$productId')),
        findsOneWidget,
      );
      final Text quantity = tester.widget<Text>(
        find.byKey(ValueKey<String>('stock-quantity-$productId')),
      );
      expect(quantity.style?.color, isNotNull);
    });

    await driver.step('报表包装形态：按形态明细、叶件汇总与库存汇总', () async {
      await openReportsPackagingTab(tester);
      await expectPackagingLeafQtyMetric(
        tester,
        'report-packaging-total-sale-leaf-qty',
        '86',
      );
      await expectPackagingLeafQtyMetric(
        tester,
        'report-packaging-total-net-leaf-qty',
        '86',
      );
      final Finder boxTitle = find.text('娃哈哈（水） · 箱 · 箱');
      await revealFinder(tester, boxTitle);
      expect(boxTitle, findsOneWidget);
      final Finder rowTitle = find.text('娃哈哈（水） · 排 · 箱/排');
      await revealFinder(tester, rowTitle);
      expect(rowTitle, findsOneWidget);
      final Finder bottleTitle = find.text('娃哈哈（水） · 瓶 · 箱/排/瓶');
      await revealFinder(tester, bottleTitle);
      expect(bottleTitle, findsOneWidget);

      final Finder boxDetail = find.textContaining('销售 1 件 / 72 叶件 · 72.00');
      await revealFinder(tester, boxDetail);
      expect(boxDetail, findsOneWidget);
      final Finder rowDetail = find.textContaining('销售 2 件 / 12 叶件 · 12.00');
      await revealFinder(tester, rowDetail);
      expect(rowDetail, findsOneWidget);
      final Finder bottleDetail = find.textContaining('销售 2 件 / 2 叶件 · 2.00');
      await revealFinder(tester, bottleDetail);
      expect(bottleDetail, findsOneWidget);
      expect(find.text('86.00'), findsWidgets);

      final Finder inventory = find.byKey(
        ValueKey<String>('report-inventory-row-$productId'),
      );
      await revealFinder(tester, inventory);
      final Text inventoryText = tester.widget<Text>(inventory);
      expect(inventoryText.data, '娃哈哈（水）：-1 瓶 · 负库存');
      expect(inventoryText.style?.color, isNotNull);
    });
  });
}
