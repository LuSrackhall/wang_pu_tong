import 'package:ledger_sqlite/ledger_sqlite.dart';

/// 收银敏感操作的权限校验。
///
/// 第一版还没有完整的老板/店员账号体系，改价等敏感操作以管理授权码
/// 控制并记录授权人；后续接入角色权限后可替换本实现。
class CheckoutPermissions {
  CheckoutPermissions(this._eventStore);

  /// 管理授权码在账本元数据中的键。
  static const String managerPinMetaKey = 'checkout.manager_pin';

  /// 未配置管理授权码时使用的初始值。
  static const String defaultManagerPin = '8888';

  final SqliteEventStore _eventStore;

  String get _managerPin =>
      _eventStore.meta(managerPinMetaKey) ?? defaultManagerPin;

  /// 校验管理授权码是否正确。
  bool verifyManagerPin(String pin) {
    final normalized = pin.trim();
    return normalized.isNotEmpty && normalized == _managerPin;
  }

  /// 修改管理授权码；后续设置页可接入。
  void setManagerPin(String pin) {
    final normalized = pin.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('管理授权码不能为空');
    }
    _eventStore.setMeta(managerPinMetaKey, normalized);
  }
}
