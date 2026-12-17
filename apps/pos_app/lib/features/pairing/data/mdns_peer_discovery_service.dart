import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ledger_core/ledger_core.dart';
import 'package:multicast_dns/multicast_dns.dart';

import 'peer_discovery_service.dart';

/// 局域网设备发现实现：mDNS（DNS-SD）浏览 + UDP 组播信标。
///
/// mDNS 客户端只能浏览服务，无法自行广播服务记录，因此本实现额外在
/// `239.255.77.80:43701` 上发送周期信标并监听对端信标。两条路径都只
/// 输出与当前店铺匹配的设备，真正的配对关系仍由二维码配对建立。
class MdnsPeerDiscoveryService implements PeerDiscoveryService {
  MdnsPeerDiscoveryService({
    MDnsClient Function()? clientFactory,
    InternetAddress? multicastAddress,
    int beaconPort = PeerAnnouncement.defaultPort,
    Duration announceInterval = const Duration(seconds: 5),
    Duration mdnsPollInterval = const Duration(seconds: 10),
  }) : _clientFactory = clientFactory ?? MDnsClient.new,
       _multicastAddress =
           multicastAddress ?? InternetAddress(beaconMulticastAddressText),
       _beaconPort = beaconPort,
       _announceInterval = announceInterval,
       _mdnsPollInterval = mdnsPollInterval;

  /// 组播信标地址。
  static const String beaconMulticastAddressText = '239.255.77.80';

  final MDnsClient Function() _clientFactory;
  final InternetAddress _multicastAddress;
  final int _beaconPort;
  final Duration _announceInterval;
  final Duration _mdnsPollInterval;

  final StreamController<DiscoveredPeer> _peers =
      StreamController<DiscoveredPeer>.broadcast();

  MDnsClient? _client;
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _socketSubscription;
  Timer? _announceTimer;
  PeerAnnouncement Function()? _buildAnnouncement;
  String _storeId = '';
  String _deviceId = '';
  StoreRole _role = StoreRole.terminal;
  bool _started = false;

  @override
  Stream<DiscoveredPeer> get peers => _peers.stream;

  @override
  Future<void> start({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
    StoreRole role = StoreRole.terminal,
  }) async {
    _storeId = storeId;
    _deviceId = identity.deviceId;
    _role = role;
    _buildAnnouncement = () => PeerAnnouncement.fromIdentity(
      identity,
      storeId: storeId,
      addresses: addresses,
      role: _role,
    );
    if (_started) {
      return;
    }
    _started = true;
    await _startBeacon();
    _startMdnsBrowse();
  }

  @override
  Future<void> stop() async {
    if (!_started) {
      return;
    }
    _started = false;
    _announceTimer?.cancel();
    _announceTimer = null;
    await _socketSubscription?.cancel();
    _socketSubscription = null;
    _socket?.close();
    _socket = null;
    _client?.stop();
    _client = null;
    _buildAnnouncement = null;
  }

  /// 释放资源并关闭事件流。
  Future<void> dispose() async {
    await stop();
    await _peers.close();
  }

  Future<void> _startBeacon() async {
    try {
      final RawDatagramSocket socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _beaconPort,
        reuseAddress: true,
        reusePort: true,
      );
      socket.multicastHops = 1;
      try {
        socket.joinMulticast(_multicastAddress);
      } on OSError {
        // 某些平台不允许加入组播组；仅能发送信标时仍然继续。
      }
      _socket = socket;
      _socketSubscription = socket.listen(
        _handleSocketEvent,
        onError: (Object error, StackTrace stackTrace) {
          // RawDatagramSocket.send 的失败经 microtask 从流上报，try/catch
          // 捕不到；无组播路由的环境静默降级为仅 mDNS。
          _announceTimer?.cancel();
          _announceTimer = null;
        },
      );
      _announceNow();
      _announceTimer = Timer.periodic(
        _announceInterval,
        (Timer timer) => _announceNow(),
      );
    } on SocketException {
      // 端口被占用或平台不支持组播时静默降级为仅 mDNS。
    }
  }

  void _handleSocketEvent(RawSocketEvent event) {
    final RawDatagramSocket? socket = _socket;
    if (socket == null || event != RawSocketEvent.read) {
      return;
    }
    final Datagram? datagram = socket.receive();
    if (datagram == null) {
      return;
    }
    final String raw = utf8.decode(datagram.data, allowMalformed: true);
    final PeerAnnouncement? announcement = PeerAnnouncement.tryParse(raw);
    if (announcement == null ||
        announcement.storeId != _storeId ||
        announcement.deviceId == _deviceId) {
      return;
    }
    _emit(announcement.toDiscoveredPeer());
  }

  void _announceNow() {
    final RawDatagramSocket? socket = _socket;
    final PeerAnnouncement Function()? build = _buildAnnouncement;
    if (socket == null || build == null) {
      return;
    }
    final Uint8List payload = Uint8List.fromList(utf8.encode(build().encode()));
    try {
      socket.send(payload, _multicastAddress, _beaconPort);
    } on SocketException {
      // 单次发送失败可忽略，下个周期会重试。
    }
  }

  void _startMdnsBrowse() {
    final MDnsClient client = _clientFactory();
    _client = client;
    unawaited(_browseMdns(client));
  }

  Future<void> _browseMdns(MDnsClient client) async {
    try {
      await client.start(onError: (Object error) {});
    } catch (_) {
      return;
    }
    while (_started && identical(_client, client)) {
      try {
        final Stream<PtrResourceRecord> pointerStream = client
            .lookup<PtrResourceRecord>(
              ResourceRecordQuery.serverPointer(
                MdnsPeerRecord.localServiceDomain,
              ),
              timeout: const Duration(seconds: 3),
            );
        await for (final PtrResourceRecord pointer in pointerStream) {
          if (!_started || !identical(_client, client)) {
            break;
          }
          final MdnsPeerRecord? record = await _resolveMdnsRecord(
            client,
            pointer.domainName,
          );
          if (record == null ||
              record.storeId != _storeId ||
              record.deviceId == _deviceId) {
            continue;
          }
          _emit(
            DiscoveredPeer(
              deviceId: record.deviceId,
              displayName: record.displayName,
              storeId: record.storeId,
              addresses: record.addresses,
              source: PeerDiscoverySource.mdns,
              lastSeenAt: DateTime.now().toUtc(),
              publicKey: record.publicKey,
              role: record.role,
            ),
          );
        }
      } catch (_) {
        // mDNS 不可用时保持静默，组播信标继续兜底。
      }
      if (!_started || !identical(_client, client)) {
        break;
      }
      await Future<void>.delayed(_mdnsPollInterval);
    }
  }

  Future<MdnsPeerRecord?> _resolveMdnsRecord(
    MDnsClient client,
    String instanceName,
  ) async {
    String txtText = '';
    try {
      final Stream<TxtResourceRecord> txtStream = client
          .lookup<TxtResourceRecord>(
            ResourceRecordQuery.text(instanceName),
            timeout: const Duration(seconds: 2),
          );
      await for (final TxtResourceRecord txt in txtStream) {
        txtText = txt.text;
        break;
      }
    } catch (_) {
      return null;
    }
    SrvResourceRecord? service;
    try {
      final Stream<SrvResourceRecord> srvStream = client
          .lookup<SrvResourceRecord>(
            ResourceRecordQuery.service(instanceName),
            timeout: const Duration(seconds: 2),
          );
      await for (final SrvResourceRecord srv in srvStream) {
        service = srv;
        break;
      }
    } catch (_) {
      service = null;
    }
    final List<String> addresses = <String>[];
    if (service != null) {
      try {
        final Stream<IPAddressResourceRecord> addressStream = client
            .lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(service.target),
              timeout: const Duration(seconds: 2),
            );
        await for (final IPAddressResourceRecord record in addressStream) {
          addresses.add('${record.address.address}:${service.port}');
        }
      } catch (_) {
        // 没有 A 记录时仍返回 TXT 中的设备信息。
      }
    }
    return MdnsPeerRecord.fromTxtText(txtText, addresses: addresses);
  }

  void _emit(DiscoveredPeer peer) {
    if (!_peers.isClosed) {
      _peers.add(peer);
    }
  }
}
