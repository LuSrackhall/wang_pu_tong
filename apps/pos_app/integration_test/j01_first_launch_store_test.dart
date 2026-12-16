// J1 首次启动 → 设置页创建店铺 → 店铺身份展示。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J1 首次启动 → 设置页创建店铺 → 店铺身份展示', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j01');

    await driver.step('首次启动落到收银页', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      expect(find.text('收银'), findsWidgets);
    });

    await driver.step('进入设置页查看店铺身份', () async {
      await tapByKey(tester, 'nav-settings');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('store-identity-value')),
      );
      expect(find.text('店铺身份'), findsWidgets);
    });

    await driver.step('点击创建店铺', () async {
      await createStoreFromSettings(tester);
    });

    await driver.step('店铺身份展示', () async {
      final String storeId = storeIdentityValue(tester);
      expect(storeId, isNotEmpty);
      expect(storeId, isNot('local-store'));
      expect(isValidEventId(storeId), isTrue);
      expect(find.text('本机创建'), findsOneWidget);
      expect(find.text('店铺 ID：$storeId'), findsOneWidget);
    });
  });
}
