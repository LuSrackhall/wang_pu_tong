// J16 未配对设备离线收银 → 报表同步差异空状态：固定 E2E。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6901234567891';
const String _productName = '离线商品';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J16 未配对设备收银完成 → 同步差异空状态', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j16');

    await driver.step('启动 App（未配对设备、空账本）', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('收银页开班（操作员店员、开班现金 0）', () async {
      await openShiftFromCheckout(tester, operatorId: '店员', openingCash: '0');
    });

    await driver.step('商品页新建商品（条码 6901234567891、名称离线商品、售价 2.5）', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        category: '',
        unit: '件',
        price: '2.5',
        initialStock: '10',
      );
    });

    await driver.step('收银页条码加购并现金结账 ¥2.50', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      expect(find.text(_productName), findsOneWidget);
      expectCheckoutTotal(tester, '¥2.50');
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥2.50'));
      expect(find.text('购物车为空'), findsOneWidget);
    });

    await driver.step('底部「报表」Tab → 「同步差异」Tab → 空状态与待同步事件队列', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      await tapByText(tester, '同步差异');
      await pumpUntilVisible(tester, find.text('未发现同步差异'));
      expect(find.text('未发现同步差异'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('sync-pending-queue')),
        findsOneWidget,
      );
      expect(find.text('待同步事件队列'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('sync-pending-count')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('sync-diff-goto-sync')),
        findsOneWidget,
      );
      expect(find.textContaining('同步差异 ·'), findsNothing);
      expect(
        find.byWidgetPredicate((Widget widget) {
          final Key? key = widget.key;
          return key is ValueKey<String> && key.value.startsWith('sync-gap-');
        }),
        findsNothing,
      );
    });
  });
}
