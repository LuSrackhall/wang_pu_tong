import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  Future<DeviceIdentity> createIdentity(String deviceId) {
    return DeviceIdentity.create(
      deviceId: deviceId,
      displayName: '设备 $deviceId',
    );
  }

  group('PairingInvite', () {
    test('编码后可完整解析', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>['192.168.1.10:8765'],
        now: DateTime.utc(2026, 12, 13, 1, 0, 0),
        nonce: 'nonce-1',
      );

      final PairingInvite parsed = PairingInvite.parse(invite.encode());

      expect(parsed.storeId, 'store-1');
      expect(parsed.deviceId, 'device-a');
      expect(parsed.deviceName, '设备 device-a');
      expect(parsed.publicKey, identity.keyPair.publicKey);
      expect(parsed.addresses, <String>['192.168.1.10:8765']);
      expect(parsed.issuedAt, DateTime.utc(2026, 12, 13, 1, 0, 0));
      expect(
        parsed.expiresAt,
        DateTime.utc(2026, 12, 13, 1, 0, 0).add(PairingInvite.defaultTtl),
      );
      expect(parsed.nonce, 'nonce-1');
    });

    test('拒绝自身配对', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>[],
      );

      expect(
        () =>
            invite.validate(localDeviceId: 'device-a', localStoreId: 'store-1'),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.selfPairing,
          ),
        ),
      );
    });

    test('拒绝其他店铺的配对码', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>[],
      );

      expect(
        () =>
            invite.validate(localDeviceId: 'device-b', localStoreId: 'store-2'),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.storeMismatch,
          ),
        ),
      );
    });

    test('同店不同设备允许配对', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>[],
      );

      expect(
        () =>
            invite.validate(localDeviceId: 'device-b', localStoreId: 'store-1'),
        returnsNormally,
      );
    });

    test('拒绝过期配对码', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>[],
        now: DateTime.utc(2026, 12, 13, 1, 0, 0),
        ttl: const Duration(minutes: 1),
      );

      expect(
        () => invite.validate(
          localDeviceId: 'device-b',
          localStoreId: 'store-1',
          now: DateTime.utc(2026, 12, 13, 1, 2, 0),
        ),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.expired,
          ),
        ),
      );
    });

    test('拒绝格式不正确的文本', () {
      expect(
        () => PairingInvite.parse('not-a-pair-code'),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.malformed,
          ),
        ),
      );
      expect(
        () => PairingInvite.parse('wpt-pair:9:AAAA'),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.unsupportedVersion,
          ),
        ),
      );
    });

    test('拒绝缺少字段的载荷', () {
      expect(
        () => PairingInvite.fromJson(<String, Object?>{
          'version': 1,
          'store_id': 'store-1',
        }),
        throwsA(isA<PairingException>()),
      );
    });

    test('createSigned 生成可验签的配对邀请并可完整解析', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = await PairingInvite.createSigned(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>['192.168.1.10:8765'],
        now: DateTime.utc(2026, 12, 13, 1, 0, 0),
        nonce: 'nonce-1',
      );

      expect(invite.hasSignature, isTrue);
      expect(await invite.verifySignature(), isTrue);
      final PairingInvite parsed = PairingInvite.parse(invite.encode());
      expect(parsed.signature, invite.signature);
      expect(await parsed.verifySignature(), isTrue);
    });

    test('篡改签名覆盖的字段后验签失败', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = await PairingInvite.createSigned(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>['192.168.1.10:8765'],
      );
      final Map<String, Object?> tampered = Map<String, Object?>.from(
        invite.toJson(),
      );
      tampered['device_name'] = '冒名设备';
      final PairingInvite parsed = PairingInvite.fromJson(tampered);

      expect(await parsed.verifySignature(), isFalse);
      await expectLater(
        parsed.validateSignature(),
        throwsA(
          isA<PairingException>().having(
            (PairingException error) => error.code,
            'code',
            PairingErrorCode.invalidSignature,
          ),
        ),
      );
    });

    test('无签名的旧格式邀请验签失败', () async {
      final DeviceIdentity identity = await createIdentity('device-a');
      final PairingInvite invite = PairingInvite.create(
        identity: identity,
        storeId: 'store-1',
        addresses: const <String>[],
      );

      expect(invite.hasSignature, isFalse);
      expect(await invite.verifySignature(), isFalse);
    });
  });
}
