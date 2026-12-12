import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('ManualPeerAddress', () {
    test('解析主机名并使用默认端口', () {
      final ManualPeerAddress address = ManualPeerAddress.parse('192.168.1.20');
      expect(address.host, '192.168.1.20');
      expect(address.port, ManualPeerAddress.defaultPort);
      expect(address.authority, '192.168.1.20:8765');
    });

    test('解析显式端口', () {
      final ManualPeerAddress address = ManualPeerAddress.parse(
        'pos-host.local:9000',
      );
      expect(address.host, 'pos-host.local');
      expect(address.port, 9000);
    });

    test('解析带方括号的 IPv6 地址', () {
      final ManualPeerAddress address = ManualPeerAddress.parse(
        '[fe80::1]:8766',
      );
      expect(address.host, 'fe80::1');
      expect(address.port, 8766);
      expect(address.authority, '[fe80::1]:8766');
    });

    test('拒绝空地址与非法端口', () {
      expect(() => ManualPeerAddress.parse('  '), throwsFormatException);
      expect(
        () => ManualPeerAddress.parse('192.168.1.20:70000'),
        throwsFormatException,
      );
      expect(
        () => ManualPeerAddress.parse('192.168.1.20:abc'),
        throwsFormatException,
      );
    });
  });

  group('MdnsPeerRecord', () {
    test('TXT 记录往返保持字段不变', () {
      const MdnsPeerRecord record = MdnsPeerRecord(
        deviceId: 'device-a',
        displayName: '收银台 A',
        storeId: 'store-1',
        publicKey: 'public-key-a',
        addresses: <String>['192.168.1.10:8765'],
        role: StoreRole.storeHost,
      );

      final MdnsPeerRecord? parsed = MdnsPeerRecord.fromTxtText(
        record.txtEntries.join('\n'),
        addresses: record.addresses,
      );

      expect(parsed, isNotNull);
      expect(parsed!.deviceId, 'device-a');
      expect(parsed.displayName, '收银台 A');
      expect(parsed.storeId, 'store-1');
      expect(parsed.publicKey, 'public-key-a');
      expect(parsed.addresses, <String>['192.168.1.10:8765']);
      expect(parsed.role, StoreRole.storeHost);
      expect(record.instanceName, 'device-a._wangputong._tcp.local');
    });

    test('缺少必填 TXT 键时返回 null', () {
      expect(MdnsPeerRecord.fromTxtText('device_id=device-a'), isNull);
    });
  });

  group('PeerAnnouncement', () {
    test('编码后可完整解析', () async {
      final DeviceIdentity identity = await DeviceIdentity.create(
        deviceId: 'device-a',
        displayName: '收银台 A',
      );
      final PeerAnnouncement announcement = PeerAnnouncement.fromIdentity(
        identity,
        storeId: 'store-1',
        addresses: const <String>['192.168.1.10:8765'],
        role: StoreRole.storeHost,
        now: DateTime.utc(2026, 12, 13, 1, 2, 3),
      );

      final PeerAnnouncement? parsed = PeerAnnouncement.tryParse(
        announcement.encode(),
      );

      expect(parsed, isNotNull);
      expect(parsed!.deviceId, 'device-a');
      expect(parsed.displayName, '收银台 A');
      expect(parsed.storeId, 'store-1');
      expect(parsed.publicKey, identity.keyPair.publicKey);
      expect(parsed.addresses, <String>['192.168.1.10:8765']);
      expect(parsed.role, StoreRole.storeHost);
      expect(parsed.sentAt, DateTime.utc(2026, 12, 13, 1, 2, 3));
    });

    test('旧版信标缺少 role 字段时按终端解析', () {
      final PeerAnnouncement? parsed = PeerAnnouncement.tryParse(
        '{"protocol":"wpt-peer-announce","version":1,'
        '"device_id":"device-a","device_name":"收银台 A","store_id":"store-1",'
        '"public_key":"public-key-a","addresses":[],'
        '"sent_at":"2026-12-13T01:02:03Z"}',
      );

      expect(parsed, isNotNull);
      expect(parsed!.role, StoreRole.terminal);
      expect(parsed.toDiscoveredPeer().isStoreHost, isFalse);
    });

    test('非法输入返回 null', () {
      expect(PeerAnnouncement.tryParse('not-json'), isNull);
      expect(PeerAnnouncement.tryParse('{"protocol":"other"}'), isNull);
      expect(
        PeerAnnouncement.tryParse(
          '{"protocol":"wpt-peer-announce","version":2}',
        ),
        isNull,
      );
    });

    test('转换为发现结果时标记为组播信标来源', () async {
      final DeviceIdentity identity = await DeviceIdentity.create(
        deviceId: 'device-a',
      );
      final DiscoveredPeer peer = PeerAnnouncement.fromIdentity(
        identity,
        storeId: 'store-1',
        addresses: const <String>[],
      ).toDiscoveredPeer();

      expect(peer.deviceId, 'device-a');
      expect(peer.source, PeerDiscoverySource.beacon);
    });
  });
}
