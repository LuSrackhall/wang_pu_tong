import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'pairing_local_store.dart';

/// 配对资料的安全存储后端（便于测试注入内存实现）。
abstract class PairingSecretStore {
  Future<String?> read();

  Future<void> write(String value);

  Future<void> delete();
}

/// 基于系统安全存储（Keychain / Keystore / DPAPI 等）的配对资料存储。
class FlutterPairingSecretStore implements PairingSecretStore {
  const FlutterPairingSecretStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(
      // 无 provisioning 的 macOS 构建没有 keychain-access-groups entitlement，
      // data protection keychain 会报 -34018，改用无需该权限的 legacy keychain。
      mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    ),
  }) : _storage = storage;

  static const String storageKey = 'wang_pu_tong_pairing_config_v1';

  final FlutterSecureStorage _storage;

  FlutterSecureStorage get storage => _storage;

  @override
  Future<String?> read() => _storage.read(key: storageKey);

  @override
  Future<void> write(String value) =>
      _storage.write(key: storageKey, value: value);

  @override
  Future<void> delete() => _storage.delete(key: storageKey);
}

/// 优先把配对配置（含设备私钥种子）写入系统安全存储的 [PairingLocalStore]。
///
/// 首次启动时若安全存储为空，会从旧版明文文件 [legacyStore] 读取并迁移，
/// 随后清空旧文件内容，避免设备私钥种子继续以明文 JSON 留在磁盘上。
class SecurePairingLocalStore implements PairingLocalStore {
  SecurePairingLocalStore({
    required PairingSecretStore secretStore,
    PairingLocalStore? legacyStore,
  }) : _secretStore = secretStore,
       _legacyStore = legacyStore;

  final PairingSecretStore _secretStore;
  final PairingLocalStore? _legacyStore;

  @override
  Future<String?> read() async {
    final String? secured = await _secretStore.read();
    if (secured != null) {
      return secured;
    }
    final PairingLocalStore? legacy = _legacyStore;
    if (legacy == null) {
      return null;
    }
    final String? legacyContent = await legacy.read();
    if (legacyContent == null) {
      return null;
    }
    await _secretStore.write(legacyContent);
    await legacy.write('');
    return legacyContent;
  }

  @override
  Future<void> write(String content) => _secretStore.write(content);
}
