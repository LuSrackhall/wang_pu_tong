// J18 无初始库存商品收银：库存不足警告 → 现金结账 → 负库存展示。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6900000000018';
const String _productName = '无初始库存可乐';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J18 无初始库存商品收银 → 库存不足警告 → 现金结账 → 负库存', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j18');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('建品（不填初始库存）', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        category: '饮料',
        unit: '瓶',
        price: '3.5',
      );
    });

    await driver.step('条码加购，收银行显示库存不足警告', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      final String productId = checkoutLineProductId(tester);
      await pumpUntilVisible(
        tester,
        find.byKey(ValueKey<String>('checkout-stock-warning-$productId')),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(ValueKey<String>('checkout-stock-warning-$productId')),
            )
            .data,
        '库存不足：当前库存 0 件，本单 1 件',
      );
      expectCheckoutTotal(tester, '¥3.50');
    });

    await driver.step('现金结账，允许负库存', () async {
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥3.50'));
      expect(find.text('购物车为空'), findsOneWidget);
    });

    await driver.step('库存 Tab 显示 -1 瓶负库存', () async {
      await tapByKey(tester, 'nav-inventory');
      await pumpUntilVisible(tester, find.text(_productName));
      final String productId = _productIdOf(tester);
      expect(
        tester
            .widget<Text>(
              find.byKey(ValueKey<String>('stock-quantity-$productId')),
            )
            .data,
        '-1 瓶',
      );
      expect(
        find.byKey(ValueKey<String>('stock-negative-label-$productId')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('stock-negative-icon-$productId')),
        findsOneWidget,
      );
    });
  });
}

/// 从库存列表的 tile key 中读出当前商品的 productId。
String _productIdOf(WidgetTester tester) {
  final Finder tiles = find.byWidgetPredicate((Widget widget) {
    final Key? key = widget.key;
    return key is ValueKey<String> && key.value.startsWith('stock-tile-');
  });
  expect(tiles, findsOneWidget);
  final ValueKey<String> key =
      tester.widget(tiles.first).key! as ValueKey<String>;
  return key.value.substring('stock-tile-'.length);
}
