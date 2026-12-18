import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../settings/domain/staff_role.dart';

/// 收银敏感操作的权限校验。
///
/// 员工角色（老板/店员）决定界面可见性与敏感操作权限，管理授权码用于
/// 敏感操作的授权留痕。
class CheckoutPermissions {
  CheckoutPermissions(this._eventStore);

  /// 管理授权码在账本元数据中的键。
  static const String managerPinMetaKey = 'checkout.manager_pin';

  /// 员工角色在账本元数据中的键。
  static const String staffRoleMetaKey = 'store.staff_role';

  final SqliteEventStore _eventStore;

  /// 当前员工角色；未设置时默认老板（单店自用）。
  StaffRole get staffRole =>
      StaffRole.tryParse(_eventStore.meta(staffRoleMetaKey) ?? '') ??
      StaffRole.owner;

  /// 设置当前员工角色。
  void setStaffRole(StaffRole role) {
    _eventStore.setMeta(staffRoleMetaKey, role.wireName);
  }

  /// 当前员工角色是否可查看老板专属报表与设置。
  bool get canViewOwnerOnly => staffRole.canViewReports;

  /// 当前员工角色是否可发起改价、退货、盘点等敏感操作。
  bool get canPerformSensitiveOperations =>
      staffRole.canPerformSensitiveOperations;

  /// 是否已设置过管理授权码。
  ///
  /// 未设置时所有授权码校验均不通过（不再提供 8888 默认授权码），
  /// 必须先在设置页「修改管理授权码」显式设置。
  bool get isManagerPinConfigured =>
      (_eventStore.meta(managerPinMetaKey) ?? '').trim().isNotEmpty;

  String get _managerPin => (_eventStore.meta(managerPinMetaKey) ?? '').trim();

  /// 校验管理授权码是否正确。
  bool verifyManagerPin(String pin) {
    final configured = _managerPin;
    if (configured.isEmpty) {
      return false;
    }
    final normalized = pin.trim();
    return normalized.isNotEmpty && normalized == configured;
  }

  /// 修改管理授权码。
  ///
  /// 设置页「修改管理授权码」会先校验旧授权码再调用本方法。
  void setManagerPin(String pin) {
    final normalized = pin.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('管理授权码不能为空');
    }
    _eventStore.setMeta(managerPinMetaKey, normalized);
  }
}
