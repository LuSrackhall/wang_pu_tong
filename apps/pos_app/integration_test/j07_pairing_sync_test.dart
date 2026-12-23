// J7 设置 → 设备配对 → 同步状态（离线状态）。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 单台模拟器无法完成「两台设备互扫」的完整配对，因此本旅程覆盖离线可验证的
// 配对/同步状态：本机身份与配对二维码、输入配对码的校验、未配对设备列表、
// 同步页空状态与跳转。摄像头扫码（pairing-scan）在模拟器上不可验证，按
// docs/e2e.md「未验证清单」标注，不在此假装覆盖。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J7 设备配对 → 同步状态（离线状态）', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j07');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await revealByKey(tester, 'checkout-offline-banner');
      expect(find.textContaining('离线可用：断网也能正常收银'), findsOneWidget);
      expect(find.textContaining('网络恢复后到「设置 → 同步状态」确认同步。'), findsOneWidget);
    });

    await driver.step('设置页进入设备配对', () async {
      await tapByKey(tester, 'nav-settings');
      await tapByKey(tester, 'settings-pairing');
      await pumpUntilVisible(tester, find.text('设备配对'));
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('pairing-identity')),
      );
    });

    await driver.step('本机身份与配对二维码', () async {
      expect(find.textContaining('设备 ID：'), findsWidgets);
      expect(find.textContaining('店铺：'), findsWidgets);
      await revealByKey(tester, 'pairing-qr');
      expect(find.text('我的配对二维码'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('pairing-qr')), findsOneWidget);
      await revealFinder(tester, find.textContaining('有效期至'));
      expect(find.textContaining('有效期至'), findsOneWidget);
    });

    await driver.step('未配对设备与局域网发现空状态', () async {
      await revealFinder(tester, find.text('已配对设备'));
      expect(find.text('已配对设备'), findsOneWidget);
      expect(find.text('共 0 台'), findsOneWidget);
      expect(find.text('尚未配对任何设备'), findsOneWidget);
      await revealFinder(tester, find.text('局域网发现'));
      expect(find.text('局域网发现'), findsOneWidget);
      expect(find.textContaining('暂未发现其他设备'), findsOneWidget);
    });

    await driver.step('输入配对码：空值与非法配对码给出校验提示', () async {
      await tapByKey(tester, 'pairing-enter-code');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('pairing-code-input')),
      );
      await tapByKey(tester, 'pairing-code-submit');
      await pumpUntilVisible(tester, find.text('请粘贴对方的配对码'));
      await enterTextByKey(tester, 'pairing-code-input', 'not-a-pair-code');
      await tapByKey(tester, 'pairing-code-submit');
      await pumpUntilVisible(tester, find.text('不是有效的旺铺通配对码'));
      await tapByText(tester, '取消');
      // 页面上另有「输入配对码」按钮，不能用文本判断对话框已关闭。
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('pairing-code-input')),
      );
      // 校验失败不应产生配对记录。
      await revealFinder(tester, find.text('共 0 台'));
      expect(find.text('共 0 台'), findsOneWidget);
    });

    await driver.step('返回设置并进入同步状态', () async {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapByKey(tester, 'settings-sync');
      await pumpUntilVisible(tester, find.text('同步状态'));
      await pumpUntilVisible(tester, find.text('尚未配对设备'));
      await revealFinder(tester, find.textContaining('请先在“设备配对”中添加同店设备'));
      expect(find.textContaining('请先在“设备配对”中添加同店设备'), findsOneWidget);
      await revealFinder(tester, find.textContaining('本地店铺数据已保存全部收银事件'));
      expect(
        find.text('本地店铺数据已保存全部收银事件，断网也能正常使用；配对设备后可回到本页手动同步。'),
        findsOneWidget,
      );
    });

    await driver.step('同步页空状态跳转到设备配对', () async {
      await tapByKey(tester, 'sync-goto-pairing');
      await pumpUntilVisible(tester, find.text('设备配对'));
      expect(
        find.byKey(const ValueKey<String>('pairing-identity')),
        findsOneWidget,
      );
    });
  });
}
