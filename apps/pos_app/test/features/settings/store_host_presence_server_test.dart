import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/settings/data/store_host_presence_server.dart';

void main() {
  test('店主机监听同步端口并回报店铺与角色身份', () async {
    final SocketStoreHostPresenceServer server =
        SocketStoreHostPresenceServer();
    final StoreConfig config = StoreConfig.initial(
      storeId: 'store-1',
      deviceId: 'device-host',
    ).enableStoreHost();

    await server.start(config: config, port: 0);
    addTearDown(server.stop);

    expect(server.isRunning, isTrue);
    expect(server.port, greaterThan(0));

    final Socket socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    final String response = await socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join();
    socket.destroy();

    final Map<String, Object?> payload = Map<String, Object?>.from(
      jsonDecode(response) as Map,
    );
    expect(payload['protocol'], 'wpt-hub-presence');
    expect(payload['version'], 1);
    expect(payload['store_id'], 'store-1');
    expect(payload['device_id'], 'device-host');
    expect(payload['role'], 'store_host');
  });

  test('停止后释放端口', () async {
    final SocketStoreHostPresenceServer server =
        SocketStoreHostPresenceServer();
    final StoreConfig config = StoreConfig.initial(
      storeId: 'store-1',
      deviceId: 'device-host',
    ).enableStoreHost();

    await server.start(config: config, port: 0);
    final int port = server.port;
    await server.stop();

    expect(server.isRunning, isFalse);
    expect(server.port, 0);

    final ServerSocket rebound = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      port,
    );
    addTearDown(rebound.close);
  });
}
