import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_local_store.dart';
import 'package:pos_app/features/pairing/data/pairing_secure_store.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('macOS 上配对资料回退文件存储，不走会阻塞的 flutter_secure_storage', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);

    expect(
      container.read(pairingLocalStoreProvider),
      isA<FilePairingLocalStore>(),
    );
  });

  test('非 macOS 仍走系统安全存储', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);

    expect(
      container.read(pairingLocalStoreProvider),
      isA<SecurePairingLocalStore>(),
    );
  });
}
