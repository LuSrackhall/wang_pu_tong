// J20 包装形态烟：1 条 = 10 盒 = 20 支（1 条 = 200 支）固定 E2E。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
// 覆盖设计 §10.1：入库 10 条 → 卖 1 支 → 卖 1 盒 → 卖 1 条 → 混合盘点 →
// 改 盒→支 含量后历史不回溯 → 负库存可卖且标红 → 包装形态报表。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _productName = '中华（烟）';
const String _category = '烟';
const String _barcodeTiao = '6900000000201';
const String _barcodeBox = '6900000000202';
const String _barcodeBranch = '6900000000203';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J20 包装形态烟：1 条 = 10 盒 = 200 支全流程', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j20');
    late String productId;
    late Map<String, String> formIds;

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('新建商品中华（烟）：条→盒(10)→支(20)', () async {
      await createProductWithPackagingViaUi(
        tester,
        name: _productName,
        category: _category,
        expectedSummary: '1 条 = 10 盒 = 200 支',
        forms: const <PackagingFormInput>[
          PackagingFormInput(name: '条', price: '700', barcode: _barcodeTiao),
          PackagingFormInput(
            name: '盒',
            price: '70',
            barcode: _barcodeBox,
            parentIndex: 0,
            qty: 10,
          ),
          PackagingFormInput(
            name: '支',
            price: '3.5',
            barcode: _barcodeBranch,
            parentIndex: 1,
            qty: 20,
          ),
        ],
      );
      final events = await readLedgerEvents();
      productId = productIdByName(events, _productName);
      formIds = formIdsByName(events, productId);
      expect(formIds.keys.toSet(), <String>{'条', '盒', '支'});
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

      expect(edgeQty('条', '盒'), 10);
      expect(edgeQty('盒', '支'), 20);
      expect(edgeQty('条', '盒') * edgeQty('盒', '支'), 200);
      final bindings = barcodeBindingPayloads(events, productId);
      expect(bindings, hasLength(3));
      expect(
        bindings.map((Map<String, Object?> b) => b['barcode']).toSet(),
        <String>{_barcodeTiao, _barcodeBox, _barcodeBranch},
      );
    });

    await driver.step(
      '入库 10 条：库存 2000 支，事件快照 leaf_qty_snapshot=200/leaf_qty=2000/delta=+2000',
      () async {
        await recordStockInboundViaUi(
          tester,
          productName: _productName,
          formName: '条',
          qty: '10',
        );
        await expectStockQuantity(tester, productId, '2000 支');
        await expectStockBreakdown(tester, productId, '10 条');
        final events = await readLedgerEvents();
        final moved = latestStockMoved(events, productId);
        expect(moved['direction'], 'in');
        expect(moved['qty'], 10);
        expect(moved['form_id'], formIds['条']);
        expect(moved['form_name_snapshot'], '条');
        expect(moved['form_path_snapshot'], <String>['条']);
        expect(moved['leaf_qty_snapshot'], 200);
        expect(moved['leaf_qty'], 2000);
        expect(moved['delta'], 2000);
      },
    );

    await driver.step(
      '卖 1 支：库存 1999，sale line 快照 form=支/path=[条,盒,支]/leaf=1',
      () async {
        await tapByKey(tester, 'nav-checkout');
        await addProductToCartByBarcode(tester, _barcodeBranch);
        expect(find.text('中华（烟）·支'), findsOneWidget);
        expectCheckoutTotal(tester, '¥3.50');
        await payCashViaUi(tester, '¥3.50');
        final events = await readLedgerEvents();
        final line = latestSaleLine(events);
        expect(line['product_id'], productId);
        expect(line['form_id'], formIds['支']);
        expect(line['form_name_snapshot'], '支');
        expect(line['form_path_snapshot'], <String>['条', '盒', '支']);
        expect(line['qty'], 1);
        expect(line['unit_price'], 3.5);
        expect(line['leaf_qty_snapshot'], 1);
        expect(line['leaf_qty'], 1);
        final moved = latestStockMoved(events, productId);
        expect(moved['direction'], 'out');
        expect(moved['delta'], -1);
        expect(moved['form_id'], formIds['支']);
        expect(moved['form_name_snapshot'], '支');
        expect(moved['form_path_snapshot'], <String>['条', '盒', '支']);
        expect(moved['leaf_qty_snapshot'], 1);
        expect(moved['leaf_qty'], 1);
        await tapByKey(tester, 'nav-inventory');
        await expectStockQuantity(tester, productId, '1999 支');
        await expectStockBreakdown(tester, productId, '9 条 9 盒 19 支');
      },
    );

    await driver.step('卖 1 盒：库存 1979（−20）', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeBox);
      expect(find.text('中华（烟）·盒'), findsOneWidget);
      expectCheckoutTotal(tester, '¥70.00');
      await payCashViaUi(tester, '¥70.00');
      final events = await readLedgerEvents();
      final line = latestSaleLine(events);
      expect(line['form_id'], formIds['盒']);
      expect(line['form_name_snapshot'], '盒');
      expect(line['form_path_snapshot'], <String>['条', '盒']);
      expect(line['qty'], 1);
      expect(line['unit_price'], 70);
      expect(line['leaf_qty_snapshot'], 20);
      expect(line['leaf_qty'], 20);
      final moved = latestStockMoved(events, productId);
      expect(moved['delta'], -20);
      expect(moved['form_name_snapshot'], '盒');
      expect(moved['leaf_qty_snapshot'], 20);
      expect(moved['leaf_qty'], 20);
      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '1979 支');
      await expectStockBreakdown(tester, productId, '9 条 8 盒 19 支');
    });

    await driver.step('卖 1 条：库存 1779（−200），混合展示「8 条 8 盒 19 支」', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeTiao);
      expect(find.text('中华（烟）·条'), findsOneWidget);
      expectCheckoutTotal(tester, '¥700.00');
      await payCashViaUi(tester, '¥700.00');
      final events = await readLedgerEvents();
      final line = latestSaleLine(events);
      expect(line['form_id'], formIds['条']);
      expect(line['form_name_snapshot'], '条');
      expect(line['form_path_snapshot'], <String>['条']);
      expect(line['qty'], 1);
      expect(line['unit_price'], 700);
      expect(line['leaf_qty_snapshot'], 200);
      expect(line['leaf_qty'], 200);
      final moved = latestStockMoved(events, productId);
      expect(moved['delta'], -200);
      expect(moved['form_name_snapshot'], '条');
      expect(moved['leaf_qty_snapshot'], 200);
      expect(moved['leaf_qty'], 200);
      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '1779 支');
      await expectStockBreakdown(tester, productId, '8 条 8 盒 19 支');
    });

    await driver.step('盘点「9 条 3 盒 5 支」→ 1865（delta +86）', () async {
      await recordStocktakeViaUi(
        tester,
        productName: _productName,
        formIdToQty: <String, String>{
          formIds['条']!: '9',
          formIds['盒']!: '3',
          formIds['支']!: '5',
        },
        authorizer: '店长',
        pin: '8888',
      );
      await expectStockQuantity(tester, productId, '1865 支');
      await expectStockBreakdown(tester, productId, '9 条 3 盒 5 支');
      final events = await readLedgerEvents();
      final moved = latestStockMoved(events, productId);
      expect(moved['direction'], 'adjust');
      expect(moved['qty'], 1865);
      expect(moved['delta'], 86);
      expect(moved['leaf_qty'], 1865);
      expect(moved.containsKey('form_id'), isFalse);
    });

    await driver.step(
      '改 盒→支 含量 20→10：旧 sale/stock 快照仍 20/200，库存 1865 不变',
      () async {
        final eventsBefore = await readLedgerEvents();
        final edge = packagingEdgePayloads(eventsBefore, productId).singleWhere(
          (Map<String, Object?> payload) =>
              payload['parent_form_id'] == formIds['盒'] &&
              payload['child_form_id'] == formIds['支'],
        );
        final String edgeId = edge['edge_id']! as String;
        await changeEdgeQtyViaUi(
          tester,
          productName: _productName,
          edgeId: edgeId,
          newQty: '10',
          expectedSummary: '1 条 = 10 盒 = 100 支',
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
          <String, Object?>{'qty': 10},
        ]);
        // 旧的 edge.created 事件不被改写。
        final createdEdge = packagingEdgePayloads(events, productId)
            .singleWhere(
              (Map<String, Object?> payload) => payload['edge_id'] == edgeId,
            );
        expect(createdEdge['qty'], 20);

        // 旧 sale line 快照固化：不随新结构重算。
        final lines = saleLinePayloads(events);
        final branchLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '支',
        );
        expect(branchLine['form_path_snapshot'], <String>['条', '盒', '支']);
        expect(branchLine['leaf_qty_snapshot'], 1);
        expect(branchLine['leaf_qty'], 1);
        final boxLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '盒',
        );
        expect(boxLine['form_path_snapshot'], <String>['条', '盒']);
        expect(boxLine['leaf_qty_snapshot'], 20);
        expect(boxLine['leaf_qty'], 20);
        final tiaoLine = lines.singleWhere(
          (Map<String, Object?> line) => line['form_name_snapshot'] == '条',
        );
        expect(tiaoLine['form_path_snapshot'], <String>['条']);
        expect(tiaoLine['leaf_qty_snapshot'], 200);
        expect(tiaoLine['leaf_qty'], 200);

        // 入库 10 条的快照仍 200/2000；库存 1865 不变。
        final inbound = stockMovedPayloads(events, productId).first;
        expect(inbound['form_name_snapshot'], '条');
        expect(inbound['leaf_qty_snapshot'], 200);
        expect(inbound['leaf_qty'], 2000);
        expect(inbound['delta'], 2000);

        await tapByKey(tester, 'nav-inventory');
        await tapByKey(tester, 'stock-refresh');
        await expectStockQuantity(tester, productId, '1865 支');
        await expectStockBreakdown(tester, productId, '18 条 6 盒 5 支');
      },
    );

    await driver.step('负库存可卖且标红：盘点为 0 支 → 卖 1 支 → -1 支', () async {
      await recordStocktakeViaUi(
        tester,
        productName: _productName,
        formIdToQty: <String, String>{formIds['支']!: '0'},
        authorizer: '店长',
        pin: '8888',
      );
      await expectStockQuantity(tester, productId, '0 支');
      final afterZero = await readLedgerEvents();
      final zeroMove = latestStockMoved(afterZero, productId);
      expect(zeroMove['direction'], 'adjust');
      expect(zeroMove['qty'], 0);
      expect(zeroMove['delta'], -1865);
      expect(zeroMove['form_id'], formIds['支']);
      expect(zeroMove['form_name_snapshot'], '支');
      expect(zeroMove['leaf_qty_snapshot'], 1);
      expect(zeroMove['leaf_qty'], 0);

      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeBranch);
      expect(find.text('中华（烟）·支'), findsOneWidget);
      final Finder warning = find.byKey(
        ValueKey<String>('checkout-stock-warning-$productId'),
      );
      await revealFinder(tester, warning);
      expect(tester.widget<Text>(warning).data, '库存不足：当前库存 0 件，本单 1 件');
      await payCashViaUi(tester, '¥3.50');
      final afterNegative = await readLedgerEvents();
      final negativeLine = latestSaleLine(afterNegative);
      expect(negativeLine['form_name_snapshot'], '支');
      expect(negativeLine['leaf_qty_snapshot'], 1);
      expect(negativeLine['leaf_qty'], 1);
      final negativeMove = latestStockMoved(afterNegative, productId);
      expect(negativeMove['direction'], 'out');
      expect(negativeMove['delta'], -1);
      expect(negativeMove['leaf_qty'], 1);

      await tapByKey(tester, 'nav-inventory');
      await expectStockQuantity(tester, productId, '-1 支');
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
        '222',
      );
      await expectPackagingLeafQtyMetric(
        tester,
        'report-packaging-total-net-leaf-qty',
        '222',
      );
      final Finder tiaoTitle = find.text('中华（烟） · 条 · 条');
      await revealFinder(tester, tiaoTitle);
      expect(tiaoTitle, findsOneWidget);
      final Finder boxTitle = find.text('中华（烟） · 盒 · 条/盒');
      await revealFinder(tester, boxTitle);
      expect(boxTitle, findsOneWidget);
      final Finder branchTitle = find.text('中华（烟） · 支 · 条/盒/支');
      await revealFinder(tester, branchTitle);
      expect(branchTitle, findsOneWidget);

      final Finder tiaoDetail = find.textContaining('销售 1 件 / 200 叶件 · 700.00');
      await revealFinder(tester, tiaoDetail);
      expect(tiaoDetail, findsOneWidget);
      final Finder boxDetail = find.textContaining('销售 1 件 / 20 叶件 · 70.00');
      await revealFinder(tester, boxDetail);
      expect(boxDetail, findsOneWidget);
      final Finder branchDetail = find.textContaining('销售 2 件 / 2 叶件 · 7.00');
      await revealFinder(tester, branchDetail);
      expect(branchDetail, findsOneWidget);
      expect(find.text('777.00'), findsWidgets);

      final Finder inventory = find.byKey(
        ValueKey<String>('report-inventory-row-$productId'),
      );
      await revealFinder(tester, inventory);
      final Text inventoryText = tester.widget<Text>(inventory);
      expect(inventoryText.data, '中华（烟）：-1 支 · 负库存');
      expect(inventoryText.style?.color, isNotNull);
    });
  });
}
