import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_test_support.dart';

void main() {
  group('同步握手认证', () {
    test('已配对双方签名验证通过并完成同步', () async {
      final clientKeys = await DeviceKeyPair.generate();
      final serverKeys = await DeviceKeyPair.generate();
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendSettingsEvents(client, 3, deviceId: 'client-device');

      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        authenticator: _RegistryAuthenticator(<String, String>{
          'client-device': clientKeys.publicKey,
        }),
        authRequired: true,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      final result = await SyncClient(
        ledger: client,
        deviceKeyPair: clientKeys,
        expectedPeerDeviceId: 'server-device',
        expectedPeerPublicKey: serverKeys.publicKey,
        timeout: const Duration(seconds: 5),
      ).sync(pair.client);
      final outcome = await serverFuture;

      expect(result.complete, isTrue);
      expect(outcome.failure, isNull);
      expect(server.eventCount, 3);
    });

    test('未配对客户端被拒绝', () async {
      final clientKeys = await DeviceKeyPair.generate();
      final serverKeys = await DeviceKeyPair.generate();
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'intruder-device',
      );
      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        authenticator: _RegistryAuthenticator(<String, String>{}),
        authRequired: true,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
      ).serve(pair.server);

      await expectLater(
        SyncClient(
          ledger: client,
          deviceKeyPair: clientKeys,
          timeout: const Duration(seconds: 5),
        ).sync(pair.client),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.unauthorizedDevice,
          ),
        ),
      );
      final outcome = await serverFuture;
      expect(outcome.failure?.code, SyncErrorCode.unauthorizedDevice);
      expect(server.eventCount, 0);
    });

    test('公钥与注册表不匹配被拒绝', () async {
      final registeredKeys = await DeviceKeyPair.generate();
      final attackerKeys = await DeviceKeyPair.generate();
      final serverKeys = await DeviceKeyPair.generate();
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        authenticator: _RegistryAuthenticator(<String, String>{
          'client-device': registeredKeys.publicKey,
        }),
        authRequired: true,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
      ).serve(pair.server);

      await expectLater(
        SyncClient(
          ledger: client,
          deviceKeyPair: attackerKeys,
          timeout: const Duration(seconds: 5),
        ).sync(pair.client),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.unauthorizedDevice,
          ),
        ),
      );
      final outcome = await serverFuture;
      expect(outcome.failure?.code, SyncErrorCode.unauthorizedDevice);
    });

    test('伪造签名与过期时间戳被拒绝', () async {
      final clientKeys = await DeviceKeyPair.generate();
      final serverKeys = await DeviceKeyPair.generate();
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        authenticator: _RegistryAuthenticator(<String, String>{
          'client-device': clientKeys.publicKey,
        }),
        authRequired: true,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
      ).serve(pair.server);

      final sessionId = 'forged-session';
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final nonce = 'forged-nonce';
      await pair.client.send(
        SyncHello(
          sessionId: sessionId,
          storeId: 'store-1',
          deviceId: 'client-device',
          vector: const <String, int>{},
          contiguousVector: const <String, int>{},
          publicKey: clientKeys.publicKey,
          timestamp: timestamp,
          nonce: nonce,
          signature: 'Zm9yZ2Vk',
        ).toJson(),
      );
      final message = await pair.client.receive(
        timeout: const Duration(seconds: 5),
      );
      expect(message['type'], SyncMessageType.error);
      expect(message['code'], SyncErrorCode.invalidSignature.wireName);
      final outcome = await serverFuture;
      expect(outcome.failure?.code, SyncErrorCode.invalidSignature);

      // 过期时间戳同样拒绝。
      final server2 = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final pair2 = MemoryChannelPair();
      final oldTimestamp = DateTime.now()
          .subtract(const Duration(minutes: 10))
          .millisecondsSinceEpoch;
      final signature = await clientKeys.sign(<int>[
        ...'wpt-sync-hello-v1:old-session:store-1:client-device:'
                '$oldTimestamp:old-nonce'
            .codeUnits,
      ]);
      final serverFuture2 = SyncServerSession(
        ledger: server2,
        authenticator: _RegistryAuthenticator(<String, String>{
          'client-device': clientKeys.publicKey,
        }),
        authRequired: true,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
      ).serve(pair2.server);
      await pair2.client.send(
        SyncHello(
          sessionId: 'old-session',
          storeId: 'store-1',
          deviceId: 'client-device',
          vector: const <String, int>{},
          contiguousVector: const <String, int>{},
          publicKey: clientKeys.publicKey,
          timestamp: oldTimestamp,
          nonce: 'old-nonce',
          signature: signature,
        ).toJson(),
      );
      final expiredMessage = await pair2.client.receive(
        timeout: const Duration(seconds: 5),
      );
      expect(expiredMessage['code'], SyncErrorCode.invalidSignature.wireName);
      final outcome2 = await serverFuture2;
      expect(outcome2.failure?.code, SyncErrorCode.invalidSignature);
    });

    test('客户端拒绝设备 ID 或公钥与预期不一致的服务端', () async {
      final clientKeys = await DeviceKeyPair.generate();
      final serverKeys = await DeviceKeyPair.generate();
      final otherKeys = await DeviceKeyPair.generate();
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        identityKeyPair: serverKeys,
        timeout: const Duration(seconds: 5),
      ).serve(pair.server);

      await expectLater(
        SyncClient(
          ledger: client,
          deviceKeyPair: clientKeys,
          expectedPeerDeviceId: 'server-device',
          expectedPeerPublicKey: otherKeys.publicKey,
          timeout: const Duration(seconds: 5),
        ).sync(pair.client),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.deviceMismatch,
          ),
        ),
      );
      await serverFuture;
    });
  });
}

final class _RegistryAuthenticator implements SyncAuthenticator {
  _RegistryAuthenticator(this.publicKeys);

  final Map<String, String> publicKeys;

  @override
  Future<bool> isAuthorizedDevice(String deviceId, String publicKey) async {
    return publicKeys[deviceId] == publicKey;
  }
}
