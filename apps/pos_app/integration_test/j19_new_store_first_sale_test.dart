// J19 新店首单主链路：首次启动 → 开班 → 建品 → 收银加购 → 现金结账 → 小票/库存/报表核对。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6901234567892';
const String _productName = '可口可乐330ml';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J19 新店首单主链路 → 小票/库存/报表核对', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j19');

    await driver.step('首次启动收银页提示未开班', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      expect(find.textContaining('请先开班'), findsWidgets);
    });

    await driver.step('开班现金 500', () async {
      await openShiftFromCheckout(
        tester,
        operatorId: '王小明',
        openingCash: '500',
      );
    });

    await driver.step('收银页空购物车直接新建商品（条码 6901234567892）', () async {
      await tapByKey(tester, 'checkout-new-product');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-sku-field')),
      );
      await enterTextByKey(tester, 'product-sku-field', _barcode);
      await enterTextByKey(tester, 'product-name-field', _productName);
      await enterTextByKey(tester, 'product-category-field', '饮料');
      await enterTextByKey(tester, 'product-unit-field', '瓶');
      await enterTextByKey(tester, 'product-price-field', '3.5');
      await tapByKey(tester, 'product-save-button');
      await pumpUntilVisible(tester, find.text(_productName));
      expectCheckoutTotal(tester, '¥3.50');
    });

    await driver.step('建库存单位并入库 100 瓶 → 条码加购重新入车', () async {
      await tapByKey(tester, 'nav-products');
      await openStockUnitPageViaUi(tester, _productName);
      await createStockUnitViaUi(
        tester,
        barcode: _barcode,
        unit: '瓶',
        price: '3.5',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await recordStockInboundForStockUnitViaUi(
        tester,
        productName: _productName,
        barcode: _barcode,
        unit: '瓶',
        qty: '100',
      );
      await tapByKey(tester, 'nav-checkout');
      final String productId = checkoutLineProductId(tester);
      await tapByKey(tester, 'checkout-remove-$productId');
      await addProductToCartByBarcode(tester, _barcode);
      expectCheckoutTotal(tester, '¥3.50');
    });

    await driver.step('建品后把数量加到 2，合计 ¥7.00', () async {
      expect(find.text(_productName), findsOneWidget);
      final String productId = checkoutLineProductId(tester);
      await tapByKey(tester, 'checkout-qty-plus-$productId');
      expectCheckoutTotal(tester, '¥7.00');
    });

    await driver.step('默认现金收款 7.00 完成收款，操作人继承开班操作员', () async {
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      final TextFormField operatorField = tester.widget<TextFormField>(
        find.byKey(const ValueKey<String>('checkout-payment-operator')),
      );
      expect(operatorField.controller!.text, '王小明');
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥7.00'));
      expect(find.textContaining('收款流水号：'), findsOneWidget);
      expect(find.text('购物车为空'), findsOneWidget);
    });

    await driver.step('查看小票明细合计 ¥7.00', () async {
      await tapByKey(tester, 'checkout-success-view-receipt');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('checkout-receipt-dialog')),
      );
      expect(find.text('销售小票'), findsWidgets);
      expect(find.text(_productName), findsWidgets);
      expect(find.textContaining('6901234567892'), findsWidgets);
      expect(find.text('合计 ¥7.00'), findsWidgets);
      expect(find.textContaining('小票单号：'), findsWidgets);
      await tapByKey(tester, 'checkout-receipt-close');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('checkout-receipt-dialog')),
      );
    });

    await driver.step('库存 Tab 核对剩余 98 瓶', () async {
      await tapByKey(tester, 'nav-inventory');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-movement-fab')),
      );
      expect(find.text(_productName), findsOneWidget);
      final Finder quantity = findKeyStartingWith('stock-quantity-');
      await revealFinder(tester, quantity);
      expect(tester.widget<Text>(quantity.first).data, '98 瓶');
    });

    await driver.step('报表日结核对销售额/净销售 7.00、收银单 1、现金 7.00', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      expect(find.text('7.00'), findsWidgets);
      expect(find.text('1'), findsWidgets);
      expect(find.textContaining('现金 7.00'), findsWidgets);
    });
  });
}
