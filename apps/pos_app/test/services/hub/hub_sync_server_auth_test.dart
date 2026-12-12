import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/hub/hub_sync_client.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';

import 'hub_sync_test_support.dart';

void main() {
  test('店主机只接受已登记且签名有效的配对设备', () async {
    final serverKeys = await DeviceKeyPair.generate();
    final clientKeys = await DeviceKeyPair.generate();
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final registry = PairingRegistry(<PairedDevice>[
      PairedDevice(
        deviceId: 'terminal-1',
        displayName: '终端一',
        publicKey: clientKeys.publicKey,
        storeId: 'store-1',
        addresses: const <String>[],
        pairedAt: DateTime.utc(2026, 1, 1),
      ),
    ]);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      registryLoader: () async => registry,
      identityKeyPair: serverKeys,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
      publicKey: serverKeys.publicKey,
    );

    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    appendTestEvents(terminalLedger, count: 2);
    final client = HubSyncClient(
      ledger: terminalLedger,
      deviceKeyPair: clientKeys,
    );
    final result = await client.syncHub(endpoint);
    expect(result.complete, isTrue);
    expect(hubLedger.eventCount, 2);

    final intruderKeys = await DeviceKeyPair.generate();
    final intruderLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'intruder-1',
    );
    final intruder = HubSyncClient(
      ledger: intruderLedger,
      deviceKeyPair: intruderKeys,
    );
    await expectLater(
      intruder.syncHub(endpoint),
      throwsA(
        isA<SyncException>().having(
          (error) => error.code,
          'code',
          SyncErrorCode.unauthorizedDevice,
        ),
      ),
    );
  });

  test('客户端拒绝公钥与配置不一致的服务端', () async {
    final serverKeys = await DeviceKeyPair.generate();
    final otherServerKeys = await DeviceKeyPair.generate();
    final clientKeys = await DeviceKeyPair.generate();
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final registry = PairingRegistry(<PairedDevice>[
      PairedDevice(
        deviceId: 'terminal-1',
        displayName: '终端一',
        publicKey: clientKeys.publicKey,
        storeId: 'store-1',
        addresses: const <String>[],
        pairedAt: DateTime.utc(2026, 1, 1),
      ),
    ]);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      registryLoader: () async => registry,
      identityKeyPair: otherServerKeys,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);
    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final client = HubSyncClient(
      ledger: terminalLedger,
      deviceKeyPair: clientKeys,
    );

    await expectLater(
      client.syncHub(
        StoreHubEndpoint(
          addresses: <String>['127.0.0.1:$port'],
          deviceId: 'hub-1',
          publicKey: serverKeys.publicKey,
        ),
      ),
      throwsA(
        isA<SyncException>().having(
          (error) => error.code,
          'code',
          SyncErrorCode.deviceMismatch,
        ),
      ),
    );
  });
}
