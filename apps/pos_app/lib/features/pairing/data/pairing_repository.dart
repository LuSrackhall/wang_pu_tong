import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import 'pairing_local_store.dart';

/// 本机配对配置：设备身份 + 已配对设备注册表。
final class PairingConfig {
  const PairingConfig({required this.identity, required this.registry});

  final DeviceIdentity identity;
  final PairingRegistry registry;

  PairingConfig copyWith({
    DeviceIdentity? identity,
    PairingRegistry? registry,
  }) {
    return PairingConfig(
      identity: identity ?? this.identity,
      registry: registry ?? this.registry,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'version': 1,
    'identity': identity.toJson(),
    'pairing': registry.toJson(),
  };

  factory PairingConfig.fromJson(Map<String, Object?> json) {
    final Object? identity = json['identity'];
    final Object? pairing = json['pairing'];
    if (identity is! Map) {
      throw const FormatException('identity must be a map');
    }
    return PairingConfig(
      identity: DeviceIdentity.fromJson(Map<String, Object?>.from(identity)),
      registry: PairingRegistry.fromJson(
        pairing is Map ? Map<String, Object?>.from(pairing) : null,
      ),
    );
  }
}

/// 配对配置仓储。
///
/// 首次加载时基于账本已有的设备 ID 生成设备身份并落盘；之后每次启动
/// 复用同一身份与已配对设备列表，保证重启后配对关系不丢失。
class PairingRepository {
  PairingRepository({
    required PairingLocalStore localStore,
    required String storeId,
    required this.ledgerDeviceId,
    required String defaultDisplayName,
  }) : _localStore = localStore,
       _storeId = storeId,
       _defaultDisplayName = defaultDisplayName;

  final PairingLocalStore _localStore;

  String _storeId;

  /// 当前店铺 ID；加入店铺后可通过 [adoptStoreId] 更新。
  String get storeId => _storeId;

  /// 加入店铺后切换本机使用的店铺 ID。
  void adoptStoreId(String storeId) {
    _storeId = storeId;
  }

  /// 账本中的设备 ID；设备身份复用它，避免产生第二套设备标识。
  final String ledgerDeviceId;

  final String _defaultDisplayName;

  /// 读取已有配置；文件缺失、损坏或设备 ID 不匹配时重新生成身份。
  Future<PairingConfig> load() async {
    final String? raw = await _localStore.read();
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          final PairingConfig config = PairingConfig.fromJson(
            Map<String, Object?>.from(decoded),
          );
          if (config.identity.deviceId == ledgerDeviceId) {
            return config;
          }
        }
      } on FormatException {
        // 配置损坏时重建，不阻塞应用启动。
      }
    }
    final DeviceIdentity identity = await DeviceIdentity.create(
      deviceId: ledgerDeviceId,
      displayName: _defaultDisplayName,
    );
    final PairingConfig config = PairingConfig(
      identity: identity,
      registry: PairingRegistry(),
    );
    await save(config);
    return config;
  }

  Future<void> save(PairingConfig config) {
    return _localStore.write(jsonEncode(config.toJson()));
  }
}
