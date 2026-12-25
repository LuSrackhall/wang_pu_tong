// J27 规格删除：误建条码商品 → 规格卡「删除」→ 二次确认 → 目录与商品目录不再
// 出现、原条码可重新建档；有流水商品点删除 → 明确拒绝且仍可停用；删除后历史
// 销售单/报表仍可查看、已删目标退货被拒绝。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 「已删目标退货被拒绝」按多端同步/并发把目标墓碑化的真实场景：本端
// StockRepository.deleteStockUnit 会被销售行前置拦截，用例在完成真实销售后
// 直接向 eventStore 追加一条合法 stock.unit.deleted 事件（不手工 rebuild、
// 不写快照），再走「退货与冲正」发起退货，断言 ReturnsException 文案与零新增。

import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6900000000271';
const String _productName = '误建条码商品';
const String _barcodeFlow = '6900000000272';
const String _productNameFlow = '有流水商品';
const String _barcodeSale = '6900000000273';
const String _productNameSale = '历史销售单商品';
const String _managerPin = '8888';

/// 直接向真实 SQLite 账本追加一条 stock.unit.deleted 墓碑（模拟多端同步）。
Future<void> _appendStockUnitDeleted(String stockUnitId) async {
  final Directory directory = await getApplicationSupportDirectory();
  final db = openLedgerDatabase('${directory.path}/$ledgerDatabaseFileName');
  try {
    db.execute('PRAGMA busy_timeout=5000');
    final SqliteEventStore store = SqliteEventStore(db);
    final List<LedgerEvent> events = store.eventsByHlc(limit: 5000);
    final LedgerEvent anchor = events.last;
    store.appendNew(
      storeId: anchor.storeId,
      deviceId: anchor.deviceId,
      type: LedgerEventType.stockUnitDeleted.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'reason': '多端同步墓碑',
        'operator_id': '店员',
      },
    );
  } finally {
    db.dispose();
  }
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J27 规格删除：删除成功→原条码重新建档、有流水拒绝、历史报表与退货拒绝', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j27');

    await driver.step('启动 App 并开班', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await openShiftFromCheckout(tester);
    });

    await driver.step('误建条码商品：商品 Tab 新建商品', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        unit: '件',
        price: '5.00',
      );
      expect(find.text(_productName), findsOneWidget);
    });

    String oldId = '';
    await driver.step('进入规格卡：删除按钮在停用旁', () async {
      final List<LedgerEvent> events = await readLedgerEvents();
      oldId = stockUnitIdByBarcode(events, _barcode);
      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tapByKey(tester, 'product-stock-units-manage');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-add-button')),
      );
      final Finder card = find.byKey(
        ValueKey<String>('stock-unit-card-$oldId'),
      );
      await revealFinder(tester, card);
      expect(card, findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('stock-unit-toggle-$oldId')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('stock-unit-delete-$oldId')),
        findsOneWidget,
      );
    });

    await driver.step('点删除 → 二次确认弹窗展示条码/单位/售价与后果文案', () async {
      await tapByKey(tester, 'stock-unit-delete-$oldId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-delete-dialog')),
      );
      expect(find.text('确认删除规格'), findsOneWidget);
      final Finder dialog = find.byKey(
        const ValueKey<String>('stock-unit-delete-dialog'),
      );
      expect(
        find.descendant(of: dialog, matching: find.text('条码 $_barcode · 件')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('售价 ¥5.00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('彻底删除')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('不可恢复')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('历史流水保留')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('原条码重新建档')),
        findsOneWidget,
      );
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('确认删除'), findsOneWidget);

      await tapByText(tester, '取消');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-delete-dialog')),
      );
      expect(
        find.byKey(ValueKey<String>('stock-unit-card-$oldId')),
        findsOneWidget,
      );
    });

    await driver.step('确认删除 → 回到商品列表，商品目录与库存目录不再出现', () async {
      await tapByKey(tester, 'stock-unit-delete-$oldId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-delete-dialog')),
      );
      await tapByKey(tester, 'stock-unit-delete-confirm');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-create-fab')),
      );
      await pumpUntilVisible(tester, find.text('暂无商品'));
      expect(find.text(_productName), findsNothing);
      expect(find.text('商品不存在或已被移除'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
        findsNothing,
      );

      await tapByKey(tester, 'nav-inventory');
      await pumpUntilVisible(tester, find.text('还没有商品'));
      expect(find.byKey(ValueKey<String>('stock-tile-$oldId')), findsNothing);
      expect(find.text(_productName), findsNothing);
      await tapByKey(tester, 'nav-products');
      await pumpUntilVisible(tester, find.text('暂无商品'));
    });

    await driver.step('原条码可重新建档：同条码新建商品成功，新 stockUnitId 不同于旧', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        unit: '件',
        price: '5.00',
      );
      final List<LedgerEvent> afterEvents = await readLedgerEvents();
      final List<LedgerEvent> deleted = afterEvents
          .where((LedgerEvent e) => e.type == 'stock.unit.deleted')
          .toList();
      expect(deleted, hasLength(1));
      expect(deleted.single.payload['stock_unit_id'], oldId);
      expect(deleted.single.payload['reason'], '误建/录入错误');
      expect(deleted.single.payload['operator_id'], '店员');

      final List<LedgerEvent> created = afterEvents
          .where(
            (LedgerEvent e) =>
                e.type == 'stock.unit.created' &&
                e.payload['barcode'] == _barcode,
          )
          .toList();
      expect(created, hasLength(2));
      final String newId = created.last.payload['stock_unit_id']! as String;
      expect(newId, isNot(oldId));

      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tapByKey(tester, 'product-stock-units-manage');
      await pumpUntilVisible(
        tester,
        find.byKey(ValueKey<String>('stock-unit-card-$newId')),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    });

    String flowId = '';
    await driver.step('有流水商品：新建带期初库存的商品并进入规格卡', () async {
      await createProductViaUi(
        tester,
        sku: _barcodeFlow,
        name: _productNameFlow,
        unit: '件',
        price: '3.00',
        initialStock: '10',
      );
      final List<LedgerEvent> events = await readLedgerEvents();
      flowId = stockUnitIdByBarcode(events, _barcodeFlow);
      await tapByKey(tester, 'nav-products');
      await pumpUntilVisible(tester, find.text(_productNameFlow));
      await tapByText(tester, _productNameFlow);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tapByKey(tester, 'product-stock-units-manage');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-add-button')),
      );
    });

    await driver.step('有流水商品点删除 → 明确拒绝且状态不变', () async {
      await tapByKey(tester, 'stock-unit-delete-$flowId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-delete-dialog')),
      );
      await tapByKey(tester, 'stock-unit-delete-confirm');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unit-delete-error')),
      );
      final Text error = tester.widget<Text>(
        find.byKey(const ValueKey<String>('stock-unit-delete-error')),
      );
      expect(error.data, contains('该规格暂不能删除：'));
      expect(error.data, contains('当前库存余额不为 0'));
      expect(error.data, contains('存在库存流水（含期初库存）'));
      expect(error.data, contains('请先改用「停用」'));
      expect(
        find.byKey(ValueKey<String>('stock-unit-card-$flowId')),
        findsOneWidget,
      );
      expect(
        (await readLedgerEvents()).where(
          (LedgerEvent e) =>
              e.type == 'stock.unit.deleted' &&
              e.payload['stock_unit_id'] == flowId,
        ),
        isEmpty,
      );
    });

    await driver.step('被拒后仍可停用 → 规格卡显示「已停用」', () async {
      await tapByKey(tester, 'stock-unit-toggle-$flowId');
      await tester.pumpAndSettle();
      final Finder card = find.byKey(
        ValueKey<String>('stock-unit-card-$flowId'),
      );
      expect(
        find.descendant(of: card, matching: find.text('已停用')),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    });

    await driver.step('历史销售单：新建商品并完成一笔现金销售', () async {
      await createProductViaUi(
        tester,
        sku: _barcodeSale,
        name: _productNameSale,
        unit: '瓶',
        price: '6.00',
        initialStock: '10',
      );
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcodeSale);
      expect(find.text(_productNameSale), findsOneWidget);
      expectCheckoutTotal(tester, '¥6.00');
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥6.00'));
    });

    await driver.step('模拟多端同步：向已售出的目标规格追加 stock.unit.deleted 墓碑', () async {
      final List<LedgerEvent> events = await readLedgerEvents();
      final LedgerEvent saleEvent = events.lastWhere(
        (LedgerEvent e) => e.type == 'sale.committed',
      );
      final List<Object?> lines = saleEvent.payload['lines']! as List<Object?>;
      final Map<String, Object?> firstLine =
          lines.first! as Map<String, Object?>;
      final String saleStockUnitId = firstLine['stock_unit_id']! as String;
      expect(saleStockUnitId, stockUnitIdByBarcode(events, _barcodeSale));
      await _appendStockUnitDeleted(saleStockUnitId);
      expect(
        (await readLedgerEvents()).where(
          (LedgerEvent e) =>
              e.type == 'stock.unit.deleted' &&
              e.payload['stock_unit_id'] == saleStockUnitId,
        ),
        hasLength(1),
      );
    });

    await driver.step('删除后历史销售单/报表仍可查看', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      expect(find.text('6.00'), findsWidgets);
      expect(find.textContaining('1 收'), findsWidgets);
      expect(find.textContaining('现金 6.00'), findsWidgets);

      await tapByKey(tester, 'nav-checkout');
      await tapByKey(tester, 'checkout-returns');
      await pumpUntilVisible(tester, findKeyStartingWith('returns-sale-tile-'));
      expect(find.textContaining(_productNameSale), findsWidgets);
      await tester.tap(findKeyStartingWith('returns-sale-tile-').first);
      await tester.pumpAndSettle();
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('return-start-button')),
      );
      expect(find.text('原单金额：¥6.00'), findsOneWidget);
      expect(find.text(_productNameSale), findsWidgets);
    });

    await driver.step('已删目标退货被拒绝：return-form-error 文案 + 零新增事件', () async {
      await tapByKey(tester, 'return-start-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('return-submit')),
      );
      await enterTextByKey(tester, 'return-reason-field', '已删规格退货');
      await enterTextByKey(tester, 'return-authorized-by-field', '店长');
      await enterTextByKey(tester, 'return-pin-field', _managerPin);
      final int beforeCount = (await readLedgerEvents()).length;
      await tapByKey(tester, 'return-submit');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('return-form-error')),
      );
      final Text error = tester.widget<Text>(
        find.byKey(const ValueKey<String>('return-form-error')),
      );
      expect(error.data, '该商品规格已删除，历史单据仅可查看，不能退货：$_productNameSale');
      final List<LedgerEvent> afterEvents = await readLedgerEvents();
      expect(afterEvents.length, beforeCount);
      expect(
        afterEvents.where((LedgerEvent e) => e.type == 'return.committed'),
        isEmpty,
      );
    });
  });
}
