import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../checkout/domain/checkout_permissions.dart';
import '../domain/staff_role.dart';

/// 当前员工角色（老板/店员），持久化在账本元数据中。
final staffRoleProvider = AsyncNotifierProvider<StaffRoleController, StaffRole>(
  StaffRoleController.new,
);

class StaffRoleController extends AsyncNotifier<StaffRole> {
  @override
  Future<StaffRole> build() async {
    try {
      final store = await ref.watch(eventStoreProvider.future);
      return CheckoutPermissions(store).staffRole;
    } catch (_) {
      // 无账本上下文（如纯组件测试）时按未设置的默认值处理。
      return StaffRole.owner;
    }
  }

  /// 切换当前员工角色并立即生效。
  Future<void> setRole(StaffRole role) async {
    final store = await ref.read(eventStoreProvider.future);
    CheckoutPermissions(store).setStaffRole(role);
    state = AsyncData<StaffRole>(role);
  }
}
