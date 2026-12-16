// J9 模拟条码：摄像头真扫码不作为 E2E 的验收项，用模拟条码数据代替
// （在扫描结果入口注入条码样本）。
//
// 走真实 App（app.main()）与真实 SQLite 账本，不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/barcode_samples.dart';
import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J9 模拟条码：扫描结果入口注入条码样本 → 条码加购 → 结账', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j09');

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
        sku: kMockBarcodeSample,
        name: '模拟条码商品',
        category: '饮料',
        unit: '瓶',
        price: '2.50',
      );
    });

    await driver.step('扫描结果入口注入条码样本', () async {
      await tapByKey(tester, 'nav-checkout');
      await injectBarcodeSample(tester, kMockBarcodeSample);
      await pumpUntilVisible(tester, find.text('模拟条码商品'));
      expect(find.text('模拟条码商品'), findsOneWidget);
    });

    await driver.step('结账', () async {
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥2.50'));
      expect(find.text('购物车为空'), findsOneWidget);
    });
  });
}
