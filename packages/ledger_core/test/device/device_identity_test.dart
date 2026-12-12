import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('DeviceKeyPair', () {
    test('生成互不相同的 32 字节私钥种子与公钥', () async {
      final DeviceKeyPair first = await DeviceKeyPair.generate();
      final DeviceKeyPair second = await DeviceKeyPair.generate();

      expect(first.privateKey, isNot(second.privateKey));
      expect(first.privateKeyBytes.length, deviceKeySeedLength);
      expect(first.publicKeyBytes.length, 32);
      expect(base64Url.decode(first.publicKey).length, 32);
    });

    test('从同一私钥种子恢复出相同公钥', () async {
      final DeviceKeyPair original = await DeviceKeyPair.generate();
      final DeviceKeyPair restored = await DeviceKeyPair.fromPrivateKey(
        original.privateKeyBytes,
      );

      expect(restored.privateKey, original.privateKey);
      expect(restored.publicKey, original.publicKey);
    });

    test('拒绝非法的私钥种子长度', () async {
      expect(
        () => DeviceKeyPair.fromPrivateKey(<int>[1, 2, 3]),
        throwsArgumentError,
      );
    });

    test('JSON 往返保持密钥不变', () async {
      final DeviceKeyPair original = await DeviceKeyPair.generate();
      final DeviceKeyPair restored = DeviceKeyPair.fromJson(original.toJson());

      expect(restored.privateKey, original.privateKey);
      expect(restored.publicKey, original.publicKey);
    });
  });

  group('DeviceIdentity', () {
    test('使用账本设备 ID 并生成默认显示名称', () async {
      final DeviceIdentity identity = await DeviceIdentity.create(
        deviceId: 'wpt-device-0001',
        now: DateTime.utc(2026, 12, 13, 1, 2, 3),
      );

      expect(identity.deviceId, 'wpt-device-0001');
      expect(identity.displayName, '设备-0001');
      expect(identity.shortDeviceId, 'wpt-devi');
      expect(identity.createdAt, DateTime.utc(2026, 12, 13, 1, 2, 3));
      expect(identity.keyPair.publicKeyBytes.length, 32);
    });

    test('省略设备 ID 时生成 UUIDv7', () async {
      final DeviceIdentity identity = await DeviceIdentity.create();

      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(identity.deviceId),
        isTrue,
      );
    });

    test('JSON 往返保持身份不变', () async {
      final DeviceIdentity identity = await DeviceIdentity.create(
        deviceId: 'device-a',
        displayName: '收银台 A',
      );
      final DeviceIdentity restored = DeviceIdentity.fromJson(
        identity.toJson(),
      );

      expect(restored.deviceId, identity.deviceId);
      expect(restored.displayName, '收银台 A');
      expect(restored.keyPair.privateKey, identity.keyPair.privateKey);
      expect(restored.keyPair.publicKey, identity.keyPair.publicKey);
      expect(restored.createdAt, identity.createdAt);
    });

    test('copyWith 仅修改显示名称', () async {
      final DeviceIdentity identity = await DeviceIdentity.create(
        deviceId: 'device-a',
      );
      final DeviceIdentity renamed = identity.copyWith(displayName: '新名称');

      expect(renamed.displayName, '新名称');
      expect(renamed.deviceId, identity.deviceId);
      expect(renamed.keyPair.publicKey, identity.keyPair.publicKey);
    });

    test('拒绝缺少字段的 JSON', () {
      expect(
        () => DeviceIdentity.fromJson(<String, Object?>{
          'device_id': 'device-a',
          'display_name': '收银台',
        }),
        throwsFormatException,
      );
    });
  });
}
