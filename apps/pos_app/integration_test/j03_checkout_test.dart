// J3 收银：加购 → 改数量 → 改价 → 挂单 → 取单 → 结账 → 支付成功。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6901234567890';
const String _productName = '可口可乐';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J3 收银：加购 → 改数量 → 改价 → 挂单 → 取单 → 结账 → 支付成功', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j03');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('开班', () async {
      await openShiftFromCheckout(tester);
    });

    await driver.step('建品', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        category: '饮料',
        unit: '瓶',
        price: '3.50',
        initialStock: '100',
      );
    });

    await driver.step('回到收银页加购', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      expect(find.text(_productName), findsOneWidget);
    });

    final String stockUnitId = checkoutLineStockUnitId(tester);

    await driver.step('改数量', () async {
      expect(
        tester
            .widget<Text>(
              find.byKey(ValueKey<String>('checkout-qty-$stockUnitId')),
            )
            .data,
        '1',
      );
      await tapByKey(tester, 'checkout-qty-plus-$stockUnitId');
      expect(
        tester
            .widget<Text>(
              find.byKey(ValueKey<String>('checkout-qty-$stockUnitId')),
            )
            .data,
        '2',
      );
      expectCheckoutTotal(tester, '¥7.00');
    });

    await driver.step('改价', () async {
      await tapByKey(tester, 'checkout-price-$stockUnitId');
      await pumpUntilVisible(tester, find.text('本单优惠价（需管理授权）'));
      await enterTextByKey(tester, 'checkout-price-field', '3.00');
      await enterTextByKey(tester, 'checkout-price-operator-field', '店长');
      await enterTextByKey(tester, 'checkout-price-pin-field', '8888');
      await tapByKey(tester, 'checkout-price-confirm');
      await pumpUntilVisible(tester, find.text('本单优惠价已生效'));
      expectCheckoutTotal(tester, '¥6.00');
      expect(find.text('授权：店长'), findsOneWidget);
    });

    await driver.step('挂单', () async {
      await tapByKey(tester, 'checkout-hold');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('checkout-hold-note')),
      );
      await enterTextByKey(tester, 'checkout-hold-note', 'E2E 挂单');
      await tapByKey(tester, 'checkout-hold-confirm');
      await pumpUntilVisible(tester, find.text('已挂单'));
      expect(find.text('取单 (1)'), findsOneWidget);
      expect(find.text('购物车为空'), findsOneWidget);
    });

    await driver.step('取单', () async {
      await tapByKey(tester, 'checkout-retrieve');
      await pumpUntilVisible(tester, find.text('E2E 挂单'));
      await tapByText(tester, 'E2E 挂单');
      await pumpUntilVisible(tester, find.text(_productName));
      expect(find.text('取单 (0)'), findsOneWidget);
      expectCheckoutTotal(tester, '¥6.00');
    });

    await driver.step('结账', () async {
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥6.00'));
      expect(find.text('购物车为空'), findsOneWidget);
      expect(find.text('共 0 件'), findsOneWidget);
    });

    await driver.step('支付成功', () async {
      expect(find.text('结账成功：¥6.00'), findsOneWidget);
      expect(find.text('购物车为空'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('checkout-success-panel')),
        findsOneWidget,
      );
    });

    await driver.step('切 Tab 再返回不残留收款成功横幅', () async {
      await tapByKey(tester, 'nav-inventory');
      await tapByKey(tester, 'nav-checkout');
      expect(
        find.byKey(const ValueKey<String>('checkout-success-panel')),
        findsNothing,
      );
      expect(find.text('收款成功'), findsNothing);
    });

    await driver.step('放弃快捷建档后条码输入框不残留', () async {
      const String unknownBarcode = '1234567890123';
      await enterTextByKey(tester, 'checkout-barcode-field', unknownBarcode);
      await tapByKey(tester, 'checkout-barcode-add');
      await pumpUntilVisible(tester, find.text('未找到条码 $unknownBarcode 对应的商品'));
      await tapByKey(tester, 'checkout-quick-add-action');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-name-field')),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('checkout-barcode-field')),
            )
            .controller!
            .text,
        isEmpty,
      );
    });
  });
}
