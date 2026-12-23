// J14 设置 → 备份与恢复 → 换机到新设备：新装空账本不出现 device_id
// 配置读取错误，非主收银机显示导出禁用提示，设为主收银机后导出可点。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

import 'dart:io';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger(seedDeviceId: false);
  });

  testWidgets('J14 设置 → 备份与恢复 → 换机到新设备', (WidgetTester tester) async {
    // flutter test 的 defaultTargetPlatform 固定为 android；本机 macOS
    // flutter-tester 跑时 pairing 会走 flutter_secure_storage（无插件）。
    // 按真实 macOS 平台改走文件存储，真机 Android 走默认值不受影响。
    if (Platform.isMacOS) {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    }
    try {
      final JourneyDriver driver = JourneyDriver(tester, journey: 'j14');

      await driver.step('新装空账本（无 device_id）→ 设置 → 备份与恢复 → 换机到新设备', () async {
        final Directory supportDirectory =
            await getApplicationSupportDirectory();
        final db = openLedgerDatabase(
          '${supportDirectory.path}/$ledgerDatabaseFileName',
        );
        try {
          final SqliteEventStore store = SqliteEventStore(db);
          expect(store.meta('device_id'), isNull);
        } finally {
          db.dispose();
        }

        await launchApp(tester);
        await pumpUntilVisible(tester, find.text('购物车为空'));
        await tapByKey(tester, 'nav-settings');
        await tapByKey(tester, 'settings-backup');
        await pumpUntilVisible(tester, find.text('备份与恢复'));
        await tapByKey(tester, 'backup-host-recovery-entry');
        await pumpUntilVisible(tester, find.text('换机到新设备'));
      });

      await driver.step('空账本不出现 device_id 配置读取错误，非主收银机显示导出禁用提示', () async {
        await pumpUntilVisible(
          tester,
          find.text('仅主收银机可以导出换机备份；请先在「主收银机角色」页将本机设为主收银机。'),
        );
        expect(find.textContaining('无法读取店铺配置'), findsNothing);
        expect(find.textContaining('账本缺少 device_id'), findsNothing);
        expect(
          find.byKey(
            const ValueKey<String>('host-recovery-export-disabled-reason'),
          ),
          findsOneWidget,
        );
        final FilledButton exportButton = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('host-recovery-export')),
        );
        expect(exportButton.onPressed, isNull);

        final Directory supportDirectory =
            await getApplicationSupportDirectory();
        final db = openLedgerDatabase(
          '${supportDirectory.path}/$ledgerDatabaseFileName',
        );
        try {
          final SqliteEventStore store = SqliteEventStore(db);
          expect(store.meta('device_id'), isNotNull);
          expect(store.meta('device_id'), isNotEmpty);
        } finally {
          db.dispose();
        }
      });

      await driver.step('主收银机角色 → 主收银机档 → 本机作为主收银机', () async {
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapByKey(tester, 'settings-hub');
        await pumpUntilVisible(tester, find.text('主收银机角色'));
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('hub-role-status')),
        );
        expect(find.text('当前角色：收银机'), findsOneWidget);
        await tapByText(tester, '主收银机档');
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('hub-store-host-switch')),
        );
        await tapByKey(tester, 'hub-store-host-switch');
        await pumpUntilVisible(tester, find.text('本机已设为主收银机'));
        await pumpUntilVisible(tester, find.text('当前角色：主收银机'));
      });

      await driver.step('设为主收银机后导出可点', () async {
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapByKey(tester, 'settings-backup');
        await pumpUntilVisible(tester, find.text('备份与恢复'));
        await tapByKey(tester, 'backup-host-recovery-entry');
        await pumpUntilVisible(tester, find.text('换机到新设备'));
        await pumpUntilGone(
          tester,
          find.byKey(
            const ValueKey<String>('host-recovery-export-disabled-reason'),
          ),
        );

        final FilledButton exportButton = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('host-recovery-export')),
        );
        expect(exportButton.onPressed, isNotNull);

        await tapByKey(tester, 'host-recovery-export');
        await pumpUntilVisible(tester, find.text('设置备份密码'));
        await tapByKey(tester, 'backup-passphrase-cancel');
        await pumpUntilGone(tester, find.text('设置备份密码'));
      });
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
