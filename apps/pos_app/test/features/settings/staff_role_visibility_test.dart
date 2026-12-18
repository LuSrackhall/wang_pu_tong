// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/settings/domain/staff_role.dart';
import 'package:pos_app/features/settings/settings_page.dart';

void main() {
  testWidgets('店员角色下设置页隐藏老板专属设置并显示提示', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta(
      CheckoutPermissions.staffRoleMetaKey,
      StaffRole.clerk.wireName,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('settings-clerk-banner')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('settings-staff-role')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('settings-change-pin')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey<String>('settings-shifts')), findsNothing);
    expect(find.text('修改管理授权码'), findsNothing);
  });

  testWidgets('设置页可切换员工角色', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('settings-staff-role')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('staff-role-option-clerk')),
    );
    await tester.pumpAndSettle();

    expect(CheckoutPermissions(store).staffRole, StaffRole.clerk);
    expect(
      find.byKey(const ValueKey<String>('settings-clerk-banner')),
      findsOneWidget,
    );
  });
}
