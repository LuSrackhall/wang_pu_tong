import 'dart:convert';

import 'device_identity.dart';

/// 设备发现来源。
enum PeerDiscoverySource {
  /// 通过 mDNS（DNS-SD）浏览发现。
  mdns,

  /// 通过局域网 UDP 组播信标发现。
  beacon,

  /// 用户手动录入的地址。
  manual,
}

/// 局域网中发现的一台设备。
final class DiscoveredPeer {
  const DiscoveredPeer({
    required this.deviceId,
    required this.displayName,
    required this.storeId,
    required this.addresses,
    required this.source,
    required this.lastSeenAt,
  });

  final String deviceId;
  final String displayName;
  final String storeId;
  final List<String> addresses;
  final PeerDiscoverySource source;
  final DateTime lastSeenAt;
}

/// 手动 IP 兜底地址。
final class ManualPeerAddress {
  const ManualPeerAddress({required this.host, required this.port});

  /// 默认同步端口（与同步服务保持一致）。
  static const int defaultPort = 8765;

  /// 解析 `host`、`host:port` 或 `[ipv6]:port`。
  factory ManualPeerAddress.parse(String raw, {int defaultPort = defaultPort}) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('地址不能为空');
    }
    String host;
    int port = defaultPort;
    if (trimmed.startsWith('[')) {
      final int closing = trimmed.indexOf(']');
      if (closing <= 1) {
        throw FormatException('IPv6 地址格式不正确：$raw');
      }
      host = trimmed.substring(1, closing);
      final String remainder = trimmed.substring(closing + 1);
      if (remainder.isNotEmpty) {
        if (!remainder.startsWith(':')) {
          throw FormatException('地址格式不正确：$raw');
        }
        port = _parsePort(remainder.substring(1), raw);
      }
    } else {
      final int colonCount = ':'.allMatches(trimmed).length;
      if (colonCount > 1) {
        // 裸 IPv6 地址不接受端口后缀，避免歧义。
        host = trimmed;
      } else if (colonCount == 1) {
        final int separator = trimmed.indexOf(':');
        host = trimmed.substring(0, separator);
        port = _parsePort(trimmed.substring(separator + 1), raw);
      } else {
        host = trimmed;
      }
    }
    if (host.trim().isEmpty) {
      throw FormatException('主机地址不能为空：$raw');
    }
    return ManualPeerAddress(host: host.trim(), port: port);
  }

  final String host;
  final int port;

  /// 归一化的 `host:port`（IPv6 自动加方括号）。
  String get authority {
    final bool isIpv6 = host.contains(':');
    return isIpv6 ? '[$host]:$port' : '$host:$port';
  }

  @override
  String toString() => authority;

  static int _parsePort(String rawPort, String source) {
    final int? port = int.tryParse(rawPort);
    if (port == null || port < 1 || port > 65535) {
      throw FormatException('端口不合法：$source');
    }
    return port;
  }
}

/// mDNS（DNS-SD）服务记录中的设备信息。
///
/// 服务类型统一为 `_wangputong._tcp.local`，实例名使用设备 ID，
/// TXT 记录携带 `device_id`、`store_id`、`device_name`、`public_key`。
final class MdnsPeerRecord {
  const MdnsPeerRecord({
    required this.deviceId,
    required this.displayName,
    required this.storeId,
    required this.publicKey,
    required this.addresses,
  });

  /// DNS-SD 服务类型。
  static const String serviceType = '_wangputong._tcp';

  /// 完整的本地域名。
  static const String localServiceDomain = '$serviceType.local';

  final String deviceId;
  final String displayName;
  final String storeId;
  final String publicKey;
  final List<String> addresses;

  /// 服务的实例名（设备 ID + 服务类型）。
  String get instanceName => '$deviceId.$localServiceDomain';

  /// 需要写入 TXT 记录的键值对。
  List<String> get txtEntries => <String>[
    'device_id=$deviceId',
    'store_id=$storeId',
    'device_name=$displayName',
    'public_key=$publicKey',
  ];

  /// 从 mDNS TXT 文本解析；缺少必填键时返回 null。
  static MdnsPeerRecord? fromTxtText(
    String text, {
    List<String> addresses = const <String>[],
  }) {
    final Map<String, String> values = <String, String>{};
    for (final String line in text.split(RegExp(r'[\r\n]+'))) {
      final int separator = line.indexOf('=');
      if (separator <= 0) {
        continue;
      }
      values[line.substring(0, separator).trim()] = line
          .substring(separator + 1)
          .trim();
    }
    final String? deviceId = values['device_id'];
    final String? storeId = values['store_id'];
    final String? deviceName = values['device_name'];
    final String? publicKey = values['public_key'];
    if (deviceId == null ||
        deviceId.isEmpty ||
        storeId == null ||
        storeId.isEmpty ||
        deviceName == null ||
        deviceName.isEmpty ||
        publicKey == null ||
        publicKey.isEmpty) {
      return null;
    }
    return MdnsPeerRecord(
      deviceId: deviceId,
      displayName: deviceName,
      storeId: storeId,
      publicKey: publicKey,
      addresses: List<String>.unmodifiable(addresses),
    );
  }
}

/// 局域网 UDP 组播信标载荷。
///
/// mDNS 客户端只能浏览服务、不能自行广播服务；本应用在 `dart:io` 上
/// 额外使用一条轻量 UDP 组播信标（`239.255.77.80:43701`）完成设备自
/// 报，使两台已安装本应用的设备在同一局域网内可以直接互相发现。
final class PeerAnnouncement {
  const PeerAnnouncement({
    required this.deviceId,
    required this.displayName,
    required this.storeId,
    required this.publicKey,
    required this.addresses,
    required this.sentAt,
  });

  /// 信标协议标识。
  static const String protocol = 'wpt-peer-announce';

  /// 信标版本。
  static const int version = 1;

  /// 默认组播端口。
  static const int defaultPort = 43701;

  factory PeerAnnouncement.fromIdentity(
    DeviceIdentity identity, {
    required String storeId,
    required List<String> addresses,
    DateTime? now,
  }) {
    return PeerAnnouncement(
      deviceId: identity.deviceId,
      displayName: identity.displayName,
      storeId: storeId,
      publicKey: identity.keyPair.publicKey,
      addresses: List<String>.unmodifiable(addresses),
      sentAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  final String deviceId;
  final String displayName;
  final String storeId;
  final String publicKey;
  final List<String> addresses;
  final DateTime sentAt;

  String encode() => jsonEncode(<String, Object?>{
    'protocol': protocol,
    'version': version,
    ...toJson(),
  });

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'device_name': displayName,
    'store_id': storeId,
    'public_key': publicKey,
    'addresses': addresses,
    'sent_at': sentAt.toIso8601String(),
  };

  /// 解析组播信标；任何非法输入返回 null（网络数据不可信）。
  static PeerAnnouncement? tryParse(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) {
      return null;
    }
    final Map<String, Object?> json = Map<String, Object?>.from(decoded);
    if (json['protocol'] != protocol || json['version'] != version) {
      return null;
    }
    final Object? deviceId = json['device_id'];
    final Object? deviceName = json['device_name'];
    final Object? storeId = json['store_id'];
    final Object? publicKey = json['public_key'];
    final Object? rawAddresses = json['addresses'];
    final Object? rawSentAt = json['sent_at'];
    if (deviceId is! String ||
        deviceId.isEmpty ||
        deviceName is! String ||
        deviceName.isEmpty ||
        storeId is! String ||
        storeId.isEmpty ||
        publicKey is! String ||
        publicKey.isEmpty ||
        rawAddresses is! List ||
        rawSentAt is! String) {
      return null;
    }
    final DateTime? sentAt = DateTime.tryParse(rawSentAt);
    if (sentAt == null) {
      return null;
    }
    return PeerAnnouncement(
      deviceId: deviceId,
      displayName: deviceName,
      storeId: storeId,
      publicKey: publicKey,
      addresses: List<String>.unmodifiable(<String>[
        for (final Object? address in rawAddresses)
          if (address is String && address.isNotEmpty) address,
      ]),
      sentAt: sentAt.toUtc(),
    );
  }

  DiscoveredPeer toDiscoveredPeer() {
    return DiscoveredPeer(
      deviceId: deviceId,
      displayName: displayName,
      storeId: storeId,
      addresses: addresses,
      source: PeerDiscoverySource.beacon,
      lastSeenAt: sentAt,
    );
  }
}
