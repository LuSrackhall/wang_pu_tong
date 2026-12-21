// J15 断网现金收银全流程：开班现金 0 → 建品 → 条码加购 → 现金结账 → 日结/班结核对。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6901234567890';
const String _productName = '可乐';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J15 断网现金收银全流程 → 报表日结/班结核对', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j15');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('商品页新建商品（条码 6901234567890、名称可乐、售价 3.5）', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        category: '',
        unit: '件',
        price: '3.5',
      );
    });

    await driver.step('收银页条码加购，合计 ¥3.50', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      expect(find.text('$_productName·件'), findsOneWidget);
      expectCheckoutTotal(tester, '¥3.50');
    });

    await driver.step('现金结账 ¥3.50 → 完成收款', () async {
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥3.50'));
      expect(find.text('购物车为空'), findsOneWidget);
    });

    await driver.step('报表日结显示销售额/净销售 3.50、收银单 1 收、支付方式现金 3.50', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      expect(find.text('销售额'), findsWidgets);
      expect(find.text('3.50'), findsWidgets);
      expect(find.text('净销售'), findsWidgets);
      expect(find.text('1 收 / 0 退 / 0 冲'), findsWidgets);
      expect(find.text('支付方式：现金 3.50'), findsWidgets);
    });

    await driver.step('报表班结显示应有现金 3.50', () async {
      await tapByText(tester, '班结');
      await pumpUntilVisible(tester, find.textContaining('应有现金'));
      expect(find.text('3.50'), findsWidgets);
    });
  });
}
