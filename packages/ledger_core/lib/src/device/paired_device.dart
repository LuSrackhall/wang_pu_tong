/// 已配对设备记录。
final class PairedDevice {
  const PairedDevice({
    required this.deviceId,
    required this.displayName,
    required this.publicKey,
    required this.storeId,
    required this.addresses,
    required this.pairedAt,
    this.lastSeenAt,
  });

  /// 对端设备 ID。
  final String deviceId;

  /// 对端设备名称。
  final String displayName;

  /// 对端 Ed25519 公钥（base64url）。
  final String publicKey;

  /// 对端所属店铺 ID。
  final String storeId;

  /// 可尝试连接的 `host:port` 地址列表。
  final List<String> addresses;

  /// 完成配对的时间（UTC）。
  final DateTime pairedAt;

  /// 最近一次在局域网中发现该设备的时间（UTC）；仅内存态使用。
  final DateTime? lastSeenAt;

  PairedDevice copyWith({
    String? displayName,
    List<String>? addresses,
    DateTime? lastSeenAt,
  }) {
    return PairedDevice(
      deviceId: deviceId,
      displayName: displayName ?? this.displayName,
      publicKey: publicKey,
      storeId: storeId,
      addresses: List<String>.unmodifiable(addresses ?? this.addresses),
      pairedAt: pairedAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'display_name': displayName,
    'public_key': publicKey,
    'store_id': storeId,
    'addresses': addresses,
    'paired_at': pairedAt.toIso8601String(),
    if (lastSeenAt != null) 'last_seen_at': lastSeenAt!.toIso8601String(),
  };

  factory PairedDevice.fromJson(Map<String, Object?> json) {
    final Object? deviceId = json['device_id'];
    final Object? displayName = json['display_name'];
    final Object? publicKey = json['public_key'];
    final Object? storeId = json['store_id'];
    final Object? rawAddresses = json['addresses'];
    final Object? pairedAt = json['paired_at'];
    final Object? lastSeenAt = json['last_seen_at'];
    if (deviceId is! String || deviceId.trim().isEmpty) {
      throw const FormatException('device_id must be a non-empty string');
    }
    if (displayName is! String || displayName.trim().isEmpty) {
      throw const FormatException('display_name must be a non-empty string');
    }
    if (publicKey is! String || publicKey.trim().isEmpty) {
      throw const FormatException('public_key must be a non-empty string');
    }
    if (storeId is! String || storeId.trim().isEmpty) {
      throw const FormatException('store_id must be a non-empty string');
    }
    if (rawAddresses is! List) {
      throw const FormatException('addresses must be a list');
    }
    if (pairedAt is! String) {
      throw const FormatException('paired_at must be an ISO-8601 string');
    }
    final DateTime? parsedPairedAt = DateTime.tryParse(pairedAt);
    if (parsedPairedAt == null) {
      throw const FormatException('paired_at must be an ISO-8601 string');
    }
    final DateTime? parsedLastSeenAt = lastSeenAt is String
        ? DateTime.tryParse(lastSeenAt)
        : null;
    final List<String> addresses = <String>[];
    for (final Object? address in rawAddresses) {
      if (address is! String) {
        throw const FormatException('addresses entries must be strings');
      }
      addresses.add(address);
    }
    return PairedDevice(
      deviceId: deviceId,
      displayName: displayName,
      publicKey: publicKey,
      storeId: storeId,
      addresses: List<String>.unmodifiable(addresses),
      pairedAt: parsedPairedAt.toUtc(),
      lastSeenAt: parsedLastSeenAt?.toUtc(),
    );
  }
}

/// 本机已配对设备注册表（纯内存模型，持久化由调用方负责）。
final class PairingRegistry {
  PairingRegistry([Iterable<PairedDevice> devices = const <PairedDevice>[]])
    : _devices = <String, PairedDevice>{
        for (final PairedDevice device in devices) device.deviceId: device,
      };

  /// 从持久化 JSON 恢复；`devices` 缺失时视为空注册表。
  factory PairingRegistry.fromJson(Map<String, Object?>? json) {
    if (json == null) {
      return PairingRegistry();
    }
    final Object? rawDevices = json['devices'];
    if (rawDevices == null) {
      return PairingRegistry();
    }
    if (rawDevices is! List) {
      throw const FormatException('devices must be a list');
    }
    return PairingRegistry(<PairedDevice>[
      for (final Object? raw in rawDevices)
        if (raw is Map)
          PairedDevice.fromJson(Map<String, Object?>.from(raw))
        else
          throw const FormatException('devices entries must be maps'),
    ]);
  }

  final Map<String, PairedDevice> _devices;

  /// 全部已配对设备，按配对时间倒序。
  List<PairedDevice> get devices {
    final List<PairedDevice> sorted = _devices.values.toList()
      ..sort(
        (PairedDevice a, PairedDevice b) => b.pairedAt.compareTo(a.pairedAt),
      );
    return List<PairedDevice>.unmodifiable(sorted);
  }

  /// 按设备 ID 查找。
  PairedDevice? find(String deviceId) => _devices[deviceId];

  /// 新增或更新配对记录；返回是否为新设备。
  bool pair(PairedDevice device) {
    final bool isNew = !_devices.containsKey(device.deviceId);
    _devices[device.deviceId] = device;
    return isNew;
  }

  /// 更新已有记录；设备不存在时返回 null。
  PairedDevice? update(
    String deviceId, {
    String? displayName,
    List<String>? addresses,
    DateTime? lastSeenAt,
  }) {
    final PairedDevice? existing = _devices[deviceId];
    if (existing == null) {
      return null;
    }
    final PairedDevice updated = existing.copyWith(
      displayName: displayName,
      addresses: addresses,
      lastSeenAt: lastSeenAt,
    );
    _devices[deviceId] = updated;
    return updated;
  }

  /// 解除配对；返回是否删除成功。
  bool unpair(String deviceId) => _devices.remove(deviceId) != null;

  Map<String, Object?> toJson() => <String, Object?>{
    'devices': <Object?>[
      for (final PairedDevice device in devices) device.toJson(),
    ],
  };
}
