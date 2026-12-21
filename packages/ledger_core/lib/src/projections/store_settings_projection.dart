import '../event.dart';
import 'projection_support.dart';

/// 店铺设置投影：`store.settings_updated` 事件的 key/value 设置。
///
/// 未设置过的键视为未设置（读方按默认值处理）。
final class StoreSettingsProjection {
  StoreSettingsProjection();

  /// 成本核算可选模块的开关（默认 false）。
  static const String costAccountingEnabledKey = 'cost_accounting_enabled';

  final Map<String, Object?> _values = <String, Object?>{};

  Map<String, Object?> get values => Map<String, Object?>.unmodifiable(_values);

  Object? value(String key) => _values[key];

  /// 成本核算可选模块是否启用：默认关闭（false）。
  bool get costAccountingEnabled => _values[costAccountingEnabledKey] == true;

  void apply(DomainEvent event) {
    if (event.type != 'store.settings_updated') {
      return;
    }
    final key = projectionString(event.payload, 'key').trim();
    if (key.isEmpty) {
      throw const FormatException(
        'store.settings_updated key must not be empty',
      );
    }
    _values[key] = event.payload['value'];
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'values': <String, Object?>{..._values},
  };

  factory StoreSettingsProjection.fromJson(Map<String, Object?> json) {
    final projection = StoreSettingsProjection();
    final raw = json['values'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        projection._values[entry.key.toString()] = entry.value;
      }
    }
    return projection;
  }
}
