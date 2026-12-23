// J15 设置 → 主收银机角色：新装空账本（无 device_id）直接打开角色页，
// 店铺配置自动补建 device_id，角色 UI 正常渲染，不出现配置读取错误/重试态。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger(seedDeviceId: false);
  });

  testWidgets('J15 设置 → 主收银机角色：空账本不出现配置读取错误', (WidgetTester tester) async {
    // flutter test 的 defaultTargetPlatform 固定为 android；本机 macOS
    // flutter-tester 跑时 pairing 会走 flutter_secure_storage（无插件）。
    // 按真实 macOS 平台改走文件存储，真机 Android 走默认值不受影响。
    if (Platform.isMacOS) {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    }
    try {
      final JourneyDriver driver = JourneyDriver(tester, journey: 'j15');

      await driver.step('新装空账本（无 device_id）→ 设置 → 主收银机角色', () async {
        final Directory supportDirectory =
            await getApplicationSupportDirectory();
        final Database db = openLedgerDatabase(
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
        await tapByKey(tester, 'settings-hub');
        await pumpUntilVisible(tester, find.text('主收银机角色'));
      });

      await driver.step('主收银机角色 UI 正常渲染，无配置读取错误/重试态', () async {
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('hub-role-status')),
        );
        expect(find.textContaining('店铺配置加载失败'), findsNothing);
        expect(find.textContaining('账本缺少 device_id'), findsNothing);
        expect(find.textContaining('当前角色：'), findsWidgets);
        expect(find.text('重试'), findsNothing);

        final Directory supportDirectory =
            await getApplicationSupportDirectory();
        final Database db = openLedgerDatabase(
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
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
