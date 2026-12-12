import 'dart:async';
import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import 'store_config_local_store.dart';

/// 店铺配置仓储：负责 [StoreConfig] 的读取、缺省初始化与持久化。
///
/// 首次加载时生成单机档配置并落盘；文件损坏、店铺或设备 ID 不匹配时
/// 重建默认配置，避免旧配置影响当前账本。
class StoreConfigRepository {
  StoreConfigRepository({
    required StoreConfigLocalStore localStore,
    required this.storeId,
    required this.deviceId,
    DateTime Function()? clock,
  }) : _localStore = localStore,
       _clock = clock ?? DateTime.now;

  final StoreConfigLocalStore _localStore;

  /// 当前店铺 ID。
  final String storeId;

  /// 当前账本设备 ID。
  final String deviceId;

  final DateTime Function() _clock;

  final StreamController<StoreConfig> _changes =
      StreamController<StoreConfig>.broadcast();

  /// 配置保存成功后的变更流，供后台同步服务跟随角色切换。
  Stream<StoreConfig> get changes => _changes.stream;

  /// 读取配置；不存在或不可用时创建默认单机档配置并落盘。
  Future<StoreConfig> load() async {
    final String? raw = await _localStore.read();
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          final StoreConfig config = StoreConfig.fromJson(
            Map<String, Object?>.from(decoded),
          );
          if (config.storeId == storeId && config.deviceId == deviceId) {
            return config;
          }
        }
      } on FormatException {
        // 配置损坏时重建，不阻塞应用启动。
      }
    }
    final StoreConfig config = StoreConfig.initial(
      storeId: storeId,
      deviceId: deviceId,
      now: _clock(),
    );
    await save(config);
    return config;
  }

  /// 保存配置；仅允许保存当前店铺与设备的配置。
  Future<void> save(StoreConfig config) async {
    if (config.storeId != storeId) {
      throw ArgumentError.value(config.storeId, 'config.storeId', '与当前店铺不匹配');
    }
    if (config.deviceId != deviceId) {
      throw ArgumentError.value(config.deviceId, 'config.deviceId', '与当前设备不匹配');
    }
    await _localStore.write(jsonEncode(config.toJson()));
    _changes.add(config);
  }
}
