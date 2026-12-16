// J4 按原单退货 → 原因 → 确认。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6900000000002';
const String _productName = '全麦吐司';
const String _managerPin = '8888';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J4 viewport race diag（构造失败态）', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j04');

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
        category: '烘焙',
        unit: '袋',
        price: '8.00',
      );
    });

    await driver.step('收银结账生成原单', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      expect(find.text(_productName), findsOneWidget);
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥8.00'));
    });

    await driver.step('进入退货与冲正列表', () async {
      await tapByKey(tester, 'checkout-returns');
      await pumpUntilVisible(tester, findKeyStartingWith('returns-sale-tile-'));
      expect(find.textContaining(_productName), findsWidgets);
    });

    await driver.step('打开原单详情', () async {
      await tester.tap(findKeyStartingWith('returns-sale-tile-').first);
      await tester.pumpAndSettle();
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('return-start-button')),
      );
      expect(find.text('原单金额：¥8.00'), findsOneWidget);
    });

    await driver.step('发起退货并填写原因', () async {
      await tapByKey(tester, 'return-start-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('return-submit')),
      );
      await enterTextByKey(tester, 'return-reason-field', '商品破损');
      // 构造失败态：50ms 后模拟键盘异步顶起 viewInsets，把已可见的授权字段裁出树
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        tester.view.viewInsets = FakeViewPadding(
          bottom: 400 * tester.view.devicePixelRatio,
        );
      });
      await enterTextByKey(tester, 'return-authorized-by-field', '店长');
      await enterTextByKey(tester, 'return-pin-field', _managerPin);
    });

    await driver.step('确认退货', () async {
      await tapByKey(tester, 'return-submit');
      await pumpUntilVisible(tester, find.text('退货成功：退款 ¥8.00'));
      final Finder historyTitle = find.text('退货记录');
      await revealFinder(tester, historyTitle);
      expect(historyTitle, findsOneWidget);
      final Finder history = findKeyStartingWith('return-history-');
      await revealFinder(tester, history);
      expect(history, findsOneWidget);
      expect(find.textContaining('现金退款'), findsWidgets);
      expect(find.textContaining('原因：商品破损'), findsWidgets);
    });
  });
}
