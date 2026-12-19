import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/pairing/data/pairing_secure_store.dart';

import 'pairing_test_support.dart';

class _FakePairingSecretStore implements PairingSecretStore {
  String? content;
  int writeCount = 0;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String value) async {
    content = value;
    writeCount++;
  }

  @override
  Future<void> delete() async {
    content = null;
  }
}

void main() {
  test('安全存储有值时直接返回，不读旧版明文文件', () async {
    final _FakePairingSecretStore secret = _FakePairingSecretStore()
      ..content = 'secured-config';
    final InMemoryPairingLocalStore legacy = InMemoryPairingLocalStore()
      ..content = 'legacy-config';
    final SecurePairingLocalStore store = SecurePairingLocalStore(
      secretStore: secret,
      legacyStore: legacy,
    );

    expect(await store.read(), 'secured-config');
    expect(legacy.content, 'legacy-config');
  });

  test('安全存储为空时迁移旧版明文并清空旧文件', () async {
    final _FakePairingSecretStore secret = _FakePairingSecretStore();
    final InMemoryPairingLocalStore legacy = InMemoryPairingLocalStore()
      ..content = 'legacy-config';
    final SecurePairingLocalStore store = SecurePairingLocalStore(
      secretStore: secret,
      legacyStore: legacy,
    );

    expect(await store.read(), 'legacy-config');
    expect(secret.content, 'legacy-config');
    expect(legacy.content, '');
    expect(await store.read(), 'legacy-config');
  });

  test('写入只写安全存储，不再写明文文件', () async {
    final _FakePairingSecretStore secret = _FakePairingSecretStore();
    final InMemoryPairingLocalStore legacy = InMemoryPairingLocalStore();
    final SecurePairingLocalStore store = SecurePairingLocalStore(
      secretStore: secret,
      legacyStore: legacy,
    );

    await store.write('new-config');

    expect(secret.content, 'new-config');
    expect(secret.writeCount, 1);
    expect(legacy.content, isNull);
  });

  test('macOS 默认使用无需 entitlement 的 legacy keychain', () {
    const FlutterPairingSecretStore store = FlutterPairingSecretStore();
    final MacOsOptions options = store.storage.mOptions as MacOsOptions;

    expect(options.usesDataProtectionKeychain, isFalse);
  });
}
