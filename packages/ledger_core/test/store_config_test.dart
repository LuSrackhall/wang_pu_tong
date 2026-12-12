import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('StoreConfig 初始化', () {
    test('默认配置为单机档终端', () {
      final StoreConfig config = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
        now: DateTime.utc(2026, 12, 13, 1, 2, 3),
      );

      expect(config.topology, StoreTopology.standalone);
      expect(config.role, StoreRole.terminal);
      expect(config.isHubMode, isFalse);
      expect(config.isStoreHost, isFalse);
      expect(config.isHubTerminal, isFalse);
      expect(config.hub, isNull);
      expect(config.updatedAt, DateTime.utc(2026, 12, 13, 1, 2, 3));
    });

    test('拒绝空店铺或设备 ID', () {
      expect(
        () => StoreConfig(
          storeId: ' ',
          deviceId: 'device-a',
          topology: StoreTopology.standalone,
        ),
        throwsArgumentError,
      );
      expect(
        () => StoreConfig(
          storeId: 'store-1',
          deviceId: '',
          topology: StoreTopology.standalone,
        ),
        throwsArgumentError,
      );
    });
  });

  group('角色与拓扑约束', () {
    test('单机档切换为店主机档并设为店主机', () {
      final StoreConfig initial = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
      );

      final StoreConfig host = initial.enableStoreHost();

      expect(host.topology, StoreTopology.hub);
      expect(host.role, StoreRole.storeHost);
      expect(host.isStoreHost, isTrue);
      expect(host.hub, isNull);
    });

    test('店主机切回终端后可以连接新的店主机', () {
      final StoreConfig host = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-host',
      ).enableStoreHost();

      final StoreConfig terminal = host.enableHubTerminal();
      expect(terminal.isHubTerminal, isTrue);

      final StoreConfig connected = terminal.withHub(
        StoreHubEndpoint(
          addresses: const <String>['192.168.1.20:8765'],
          deviceId: 'device-host-other',
          displayName: '收银主机',
        ),
      );
      expect(connected.hub?.deviceId, 'device-host-other');
      expect(connected.hasHub, isTrue);

      final StoreConfig disconnected = connected.withoutHub();
      expect(disconnected.hasHub, isFalse);
      expect(disconnected.isHubTerminal, isTrue);
    });

    test('切回非店主机拓扑会清空店主机连接信息', () {
      final StoreConfig connected =
          StoreConfig.initial(
            storeId: 'store-1',
            deviceId: 'device-a',
          ).enableHubTerminal(
            hub: StoreHubEndpoint(
              addresses: const <String>['192.168.1.20:8765'],
            ),
          );

      expect(connected.hasHub, isTrue);

      final StoreConfig standalone = connected.withTopology(
        StoreTopology.standalone,
      );
      expect(standalone.topology, StoreTopology.standalone);
      expect(standalone.role, StoreRole.terminal);
      expect(standalone.hub, isNull);
    });

    test('非店主机档不能设置为店主机角色', () {
      expect(
        () => StoreConfig(
          storeId: 'store-1',
          deviceId: 'device-a',
          topology: StoreTopology.peer,
          role: StoreRole.storeHost,
        ),
        throwsArgumentError,
      );
    });

    test('非店主机档不能保存店主机连接信息', () {
      expect(
        () => StoreConfig(
          storeId: 'store-1',
          deviceId: 'device-a',
          topology: StoreTopology.standalone,
          hub: StoreHubEndpoint(addresses: const <String>['192.168.1.20:8765']),
        ),
        throwsArgumentError,
      );
    });

    test('店主机自身不能保存连接信息', () {
      expect(
        () => StoreConfig(
          storeId: 'store-1',
          deviceId: 'device-a',
          topology: StoreTopology.hub,
          role: StoreRole.storeHost,
          hub: StoreHubEndpoint(addresses: const <String>['192.168.1.20:8765']),
        ),
        throwsArgumentError,
      );
    });

    test('只有店主机档终端可以 withHub', () {
      final StoreConfig peer = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).withTopology(StoreTopology.peer);

      expect(
        () => peer.withHub(
          StoreHubEndpoint(addresses: const <String>['192.168.1.20:8765']),
        ),
        throwsStateError,
      );
    });
  });

  group('StoreConfig JSON', () {
    test('店主机档终端配置往返保持字段不变', () {
      final StoreConfig config = StoreConfig(
        storeId: 'store-1',
        deviceId: 'device-a',
        topology: StoreTopology.hub,
        role: StoreRole.terminal,
        hub: StoreHubEndpoint(
          addresses: const <String>['192.168.1.20:8765', '10.0.0.2:8765'],
          deviceId: 'device-host',
          displayName: '收银主机',
          publicKey: 'public-key-host',
          connectedAt: DateTime.utc(2026, 12, 13, 2, 3, 4),
        ),
        updatedAt: DateTime.utc(2026, 12, 13, 2, 3, 5),
      );

      final StoreConfig parsed = StoreConfig.fromJson(config.toJson());

      expect(parsed.storeId, 'store-1');
      expect(parsed.deviceId, 'device-a');
      expect(parsed.topology, StoreTopology.hub);
      expect(parsed.role, StoreRole.terminal);
      expect(parsed.hub?.addresses, <String>[
        '192.168.1.20:8765',
        '10.0.0.2:8765',
      ]);
      expect(parsed.hub?.deviceId, 'device-host');
      expect(parsed.hub?.displayName, '收银主机');
      expect(parsed.hub?.publicKey, 'public-key-host');
      expect(parsed.hub?.connectedAt, DateTime.utc(2026, 12, 13, 2, 3, 4));
      expect(parsed.updatedAt, DateTime.utc(2026, 12, 13, 2, 3, 5));
    });

    test('店主机角色往返保持', () {
      final StoreConfig config = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-host',
      ).enableStoreHost();

      final StoreConfig parsed = StoreConfig.fromJson(config.toJson());

      expect(parsed.topology, StoreTopology.hub);
      expect(parsed.role, StoreRole.storeHost);
      expect(parsed.isStoreHost, isTrue);
    });

    test('缺失 role 时按终端处理', () {
      final Map<String, Object?> json = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).toJson()..remove('role');

      final StoreConfig parsed = StoreConfig.fromJson(json);

      expect(parsed.role, StoreRole.terminal);
    });

    test('拒绝未知拓扑与未知角色', () {
      final Map<String, Object?> base = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).toJson();

      expect(
        () => StoreConfig.fromJson(<String, Object?>{
          ...base,
          'topology': 'unknown',
        }),
        throwsFormatException,
      );
      expect(
        () =>
            StoreConfig.fromJson(<String, Object?>{...base, 'role': 'unknown'}),
        throwsFormatException,
      );
    });

    test('拒绝不支持的配置版本与缺失字段', () {
      final Map<String, Object?> base = StoreConfig.initial(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).toJson();

      expect(
        () => StoreConfig.fromJson(<String, Object?>{...base, 'version': 99}),
        throwsFormatException,
      );
      expect(
        () => StoreConfig.fromJson(
          <String, Object?>{...base}..remove('store_id'),
        ),
        throwsFormatException,
      );
    });

    test('拒绝非法的角色与拓扑组合', () {
      final Map<String, Object?> json = <String, Object?>{
        'version': 1,
        'store_id': 'store-1',
        'device_id': 'device-a',
        'topology': 'peer',
        'role': 'store_host',
        'updated_at': DateTime.utc(2026, 12, 13).toIso8601String(),
      };

      expect(() => StoreConfig.fromJson(json), throwsFormatException);
    });

    test('拒绝空地址列表', () {
      expect(
        () => StoreHubEndpoint(addresses: const <String>[]),
        throwsArgumentError,
      );
    });
  });
}
