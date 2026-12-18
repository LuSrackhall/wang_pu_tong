import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/settings/domain/staff_role.dart';

void main() {
  test('员工角色默认老板，可设置并持久化到账本元数据', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final permissions = CheckoutPermissions(store);

    expect(permissions.staffRole, StaffRole.owner);
    expect(permissions.staffRole.canViewReports, isTrue);
    expect(permissions.staffRole.canViewOwnerSettings, isTrue);
    expect(permissions.staffRole.canPerformSensitiveOperations, isTrue);

    permissions.setStaffRole(StaffRole.clerk);
    expect(permissions.staffRole, StaffRole.clerk);
    expect(CheckoutPermissions(store).staffRole, StaffRole.clerk);
    expect(permissions.staffRole.canViewReports, isFalse);
    expect(permissions.staffRole.canViewOwnerSettings, isFalse);
    expect(permissions.staffRole.canPerformSensitiveOperations, isFalse);

    permissions.setStaffRole(StaffRole.owner);
    expect(permissions.staffRole, StaffRole.owner);
  });

  test('未知员工角色值按未设置回退为老板', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta(CheckoutPermissions.staffRoleMetaKey, 'something-else');

    expect(CheckoutPermissions(store).staffRole, StaffRole.owner);
  });

  test('未设置管理授权码时 8888 不再作为默认授权码生效', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final permissions = CheckoutPermissions(store);

    expect(permissions.isManagerPinConfigured, isFalse);
    expect(permissions.verifyManagerPin('8888'), isFalse);

    permissions.setManagerPin('2468');
    expect(permissions.isManagerPinConfigured, isTrue);
    expect(permissions.verifyManagerPin('2468'), isTrue);
    expect(permissions.verifyManagerPin('8888'), isFalse);
  });
}
