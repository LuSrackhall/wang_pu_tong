import '../event.dart';
import '../hlc.dart';
import 'projection_support.dart';

/// 店铺设置投影：`store.settings_updated` 事件的 key/value 设置。
///
/// 未设置过的键视为未设置（读方按默认值处理）。同一键的多次更新按 HLC
/// 决胜（大者胜），与事件到达顺序无关。
final class StoreSettingsProjection {
  StoreSettingsProjection();

  /// 成本核算可选模块的开关（默认 false）。
  static const String costAccountingEnabledKey = 'cost_accounting_enabled';

  final Map<String, Object?> _values = <String, Object?>{};
  final Map<String, Hlc> _valueVersions = <String, Hlc>{};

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
    final existing = _valueVersions[key];
    if (existing != null && event.hlc.compareTo(existing) <= 0) {
      return;
    }
    _values[key] = event.payload['value'];
    _valueVersions[key] = event.hlc;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'values': <String, Object?>{..._values},
    'value_versions': <String, Object?>{
      for (final entry in _valueVersions.entries)
        entry.key: entry.value.toJson(),
    },
  };

  factory StoreSettingsProjection.fromJson(Map<String, Object?> json) {
    final projection = StoreSettingsProjection();
    final raw = json['values'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        projection._values[entry.key.toString()] = entry.value;
      }
    }
    final versions = json['value_versions'];
    if (versions is Map) {
      for (final entry in versions.entries) {
        final value = entry.value;
        if (value is Map) {
          projection._valueVersions[entry.key.toString()] = Hlc.fromJson(
            Map<String, Object?>.from(value),
          );
        }
      }
    }
    return projection;
  }
}
