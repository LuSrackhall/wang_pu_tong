/// 员工角色：老板与店员（人员角色，区别于设备拓扑角色 StoreRole）。
enum StaffRole {
  owner('owner', '老板'),
  clerk('clerk', '店员');

  const StaffRole(this.wireName, this.label);

  /// 持久化使用的字符串。
  final String wireName;

  /// 界面展示名称。
  final String label;

  bool get isOwner => this == StaffRole.owner;

  bool get isClerk => this == StaffRole.clerk;

  /// 老板专属报表是否可见：店员不可查看。
  bool get canViewReports => isOwner;

  /// 老板专属设置是否可见：店员不可查看。
  bool get canViewOwnerSettings => isOwner;

  /// 改价、退货、盘点等敏感操作是否允许该角色发起。
  bool get canPerformSensitiveOperations => isOwner;

  /// 按持久化字符串查找；未知值返回 null。
  static StaffRole? tryParse(String raw) {
    final String value = raw.trim();
    for (final StaffRole role in values) {
      if (role.wireName == value) {
        return role;
      }
    }
    return null;
  }
}
