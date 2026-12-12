/// 店铺拓扑模式与设备角色配置。
///
/// 同一 App 通过 [StoreConfig] 支持单机档、同店多机档与店主机档；店主机
/// 档下由 [StoreRole.storeHost] 设备作为同步中枢，其余设备为终端。
library;

/// 店铺拓扑模式（对应实现方案 §4）。
enum StoreTopology {
  /// 单机档：仅本地库 + 导出导入。
  standalone('standalone'),

  /// 同店多机档：设备两两同步。
  peer('peer'),

  /// 店主机档：一台常开设备作为同步中枢，终端只与店主机同步。
  hub('hub'),

  /// 云中继档：第一版预留，不实现。
  cloudRelay('cloud_relay');

  const StoreTopology(this.wireName);

  /// 持久化与线路上使用的字符串。
  final String wireName;

  /// 按持久化字符串查找；未知值返回 null。
  static StoreTopology? tryParse(String raw) {
    final String value = raw.trim();
    for (final StoreTopology topology in values) {
      if (topology.wireName == value) {
        return topology;
      }
    }
    return null;
  }
}

/// 设备在店铺拓扑中的角色。
enum StoreRole {
  /// 终端：只与店主机同步（店主机档）或与其他设备对等同步（同店多机档）。
  terminal('terminal'),

  /// 店主机：店主机档下的同步中枢，持有全量账本。
  storeHost('store_host');

  const StoreRole(this.wireName);

  /// 持久化与线路上使用的字符串。
  final String wireName;

  /// 按持久化字符串查找；未知值返回 null。
  static StoreRole? tryParse(String raw) {
    final String value = raw.trim();
    for (final StoreRole role in values) {
      if (role.wireName == value) {
        return role;
      }
    }
    return null;
  }
}

/// 终端保存的店主机连接信息。
///
/// [deviceId] 为空表示用户手动录入的地址，尚未经过发现服务确认；连接
/// 校验由后续同步服务完成。
final class StoreHubEndpoint {
  StoreHubEndpoint({
    required List<String> addresses,
    this.deviceId,
    this.displayName,
    this.publicKey,
    DateTime? connectedAt,
  }) : addresses = List<String>.unmodifiable(addresses),
       connectedAt = (connectedAt ?? DateTime.now()).toUtc() {
    if (addresses.isEmpty) {
      throw ArgumentError.value(addresses, 'addresses', '不能为空');
    }
    for (final String address in addresses) {
      if (address.trim().isEmpty) {
        throw ArgumentError.value(address, 'addresses', '地址不能为空');
      }
    }
    if (deviceId != null && deviceId!.trim().isEmpty) {
      throw ArgumentError.value(deviceId, 'deviceId', '不能为空字符串');
    }
    if (displayName != null && displayName!.trim().isEmpty) {
      throw ArgumentError.value(displayName, 'displayName', '不能为空字符串');
    }
    if (publicKey != null && publicKey!.trim().isEmpty) {
      throw ArgumentError.value(publicKey, 'publicKey', '不能为空字符串');
    }
  }

  /// 可尝试连接的 `host:port` 地址列表。
  final List<String> addresses;

  /// 店主机设备 ID；手动录入地址时为 null。
  final String? deviceId;

  /// 店主机显示名称。
  final String? displayName;

  /// 店主机 Ed25519 公钥（base64url），用于后续同步校验。
  final String? publicKey;

  /// 保存连接信息的时间（UTC）。
  final DateTime connectedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'addresses': addresses,
    if (deviceId != null) 'device_id': deviceId,
    if (displayName != null) 'display_name': displayName,
    if (publicKey != null) 'public_key': publicKey,
    'connected_at': connectedAt.toIso8601String(),
  };

  factory StoreHubEndpoint.fromJson(Map<String, Object?> json) {
    final Object? rawAddresses = json['addresses'];
    if (rawAddresses is! List) {
      throw const FormatException('addresses must be a list');
    }
    final List<String> addresses = <String>[];
    for (final Object? raw in rawAddresses) {
      if (raw is! String || raw.trim().isEmpty) {
        throw const FormatException('addresses entries must be strings');
      }
      addresses.add(raw.trim());
    }
    final Object? deviceId = json['device_id'];
    final Object? displayName = json['display_name'];
    final Object? publicKey = json['public_key'];
    final Object? rawConnectedAt = json['connected_at'];
    if (deviceId != null && deviceId is! String) {
      throw const FormatException('device_id must be a string');
    }
    if (displayName != null && displayName is! String) {
      throw const FormatException('display_name must be a string');
    }
    if (publicKey != null && publicKey is! String) {
      throw const FormatException('public_key must be a string');
    }
    if (rawConnectedAt is! String) {
      throw const FormatException('connected_at must be an ISO-8601 string');
    }
    final DateTime? connectedAt = DateTime.tryParse(rawConnectedAt);
    if (connectedAt == null) {
      throw const FormatException('connected_at must be an ISO-8601 string');
    }
    if (addresses.isEmpty) {
      throw const FormatException('addresses must not be empty');
    }
    return StoreHubEndpoint(
      addresses: addresses,
      deviceId: deviceId as String?,
      displayName: displayName as String?,
      publicKey: publicKey as String?,
      connectedAt: connectedAt,
    );
  }
}

/// 本机店铺配置：拓扑模式、设备角色与店主机连接信息。
///
/// 约束：
/// - `store_host` 角色只能出现在 [StoreTopology.hub] 拓扑下；
/// - 非店主机档不能携带 [hub] 连接信息；
/// - 店主机自身不保存 [hub]（它不需要连接自己）。
final class StoreConfig {
  StoreConfig({
    required this.storeId,
    required this.deviceId,
    required this.topology,
    this.role = StoreRole.terminal,
    this.hub,
    DateTime? updatedAt,
  }) : updatedAt = (updatedAt ?? DateTime.now()).toUtc() {
    if (storeId.trim().isEmpty) {
      throw ArgumentError.value(storeId, 'storeId', '不能为空');
    }
    if (deviceId.trim().isEmpty) {
      throw ArgumentError.value(deviceId, 'deviceId', '不能为空');
    }
    if (role == StoreRole.storeHost && topology != StoreTopology.hub) {
      throw ArgumentError('store_host 角色只能用于 hub 拓扑');
    }
    if (hub != null && topology != StoreTopology.hub) {
      throw ArgumentError('只有 hub 拓扑才能保存店主机连接信息');
    }
    if (role == StoreRole.storeHost && hub != null) {
      throw ArgumentError('店主机不需要保存自己的连接信息');
    }
  }

  /// 当前配置 schema 版本。
  static const int schemaVersion = 1;

  /// 店铺 ID。
  final String storeId;

  /// 本机设备 ID。
  final String deviceId;

  /// 店铺拓扑模式。
  final StoreTopology topology;

  /// 本机角色。
  final StoreRole role;

  /// 店主机档下终端保存的连接信息；店主机或未连接时为 null。
  final StoreHubEndpoint? hub;

  /// 最近一次修改时间（UTC）。
  final DateTime updatedAt;

  /// 创建默认的单机档配置。
  factory StoreConfig.initial({
    required String storeId,
    required String deviceId,
    DateTime? now,
  }) {
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: StoreTopology.standalone,
      role: StoreRole.terminal,
      updatedAt: now,
    );
  }

  /// 是否处于店主机档。
  bool get isHubMode => topology == StoreTopology.hub;

  /// 是否为本机的店主机角色。
  bool get isStoreHost => isHubMode && role == StoreRole.storeHost;

  /// 是否为店主机档下的终端。
  bool get isHubTerminal => isHubMode && role == StoreRole.terminal;

  /// 终端是否已保存店主机连接信息。
  bool get hasHub => hub != null;

  /// 切换拓扑。
  ///
  /// 切到 [StoreTopology.hub] 时默认角色为终端；切到其他拓扑时清空
  /// 店主机连接信息。需要店主机角色时再调用 [enableStoreHost]。
  StoreConfig withTopology(StoreTopology topology, {DateTime? now}) {
    if (topology == StoreTopology.hub) {
      return enableHubTerminal(now: now);
    }
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: topology,
      role: StoreRole.terminal,
      updatedAt: now,
    );
  }

  /// 将本机切换为店主机：hub 拓扑 + store_host 角色。
  StoreConfig enableStoreHost({DateTime? now}) {
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: StoreTopology.hub,
      role: StoreRole.storeHost,
      updatedAt: now,
    );
  }

  /// 将本机切换为店主机档终端；可同时保存店主机连接信息。
  StoreConfig enableHubTerminal({StoreHubEndpoint? hub, DateTime? now}) {
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: StoreTopology.hub,
      role: StoreRole.terminal,
      hub: hub ?? this.hub,
      updatedAt: now,
    );
  }

  /// 保存/替换店主机连接信息（仅限 hub 拓扑终端）。
  StoreConfig withHub(StoreHubEndpoint endpoint, {DateTime? now}) {
    if (!isHubTerminal) {
      throw StateError('只有店主机档终端才能保存店主机连接信息');
    }
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: topology,
      role: role,
      hub: endpoint,
      updatedAt: now,
    );
  }

  /// 清除店主机连接信息（保持 hub 拓扑终端）。
  StoreConfig withoutHub({DateTime? now}) {
    return StoreConfig(
      storeId: storeId,
      deviceId: deviceId,
      topology: topology,
      role: role,
      updatedAt: now,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'version': schemaVersion,
    'store_id': storeId,
    'device_id': deviceId,
    'topology': topology.wireName,
    'role': role.wireName,
    if (hub != null) 'hub': hub!.toJson(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory StoreConfig.fromJson(Map<String, Object?> json) {
    final Object? rawVersion = json['version'];
    if (rawVersion is int && rawVersion != schemaVersion) {
      throw FormatException('不支持的店铺配置版本：$rawVersion');
    }
    final Object? storeId = json['store_id'];
    final Object? deviceId = json['device_id'];
    final Object? rawTopology = json['topology'];
    final Object? rawRole = json['role'];
    final Object? rawUpdatedAt = json['updated_at'];
    if (storeId is! String || storeId.trim().isEmpty) {
      throw const FormatException('store_id must be a non-empty string');
    }
    if (deviceId is! String || deviceId.trim().isEmpty) {
      throw const FormatException('device_id must be a non-empty string');
    }
    if (rawTopology is! String) {
      throw const FormatException('topology must be a string');
    }
    final StoreTopology? topology = StoreTopology.tryParse(rawTopology);
    if (topology == null) {
      throw FormatException('unknown topology: $rawTopology');
    }
    StoreRole role = StoreRole.terminal;
    if (rawRole != null) {
      if (rawRole is! String) {
        throw const FormatException('role must be a string');
      }
      final StoreRole? parsedRole = StoreRole.tryParse(rawRole);
      if (parsedRole == null) {
        throw FormatException('unknown role: $rawRole');
      }
      role = parsedRole;
    }
    if (rawUpdatedAt is! String) {
      throw const FormatException('updated_at must be an ISO-8601 string');
    }
    final DateTime? updatedAt = DateTime.tryParse(rawUpdatedAt);
    if (updatedAt == null) {
      throw const FormatException('updated_at must be an ISO-8601 string');
    }
    final Object? rawHub = json['hub'];
    StoreHubEndpoint? hub;
    if (rawHub != null) {
      if (rawHub is! Map) {
        throw const FormatException('hub must be a map');
      }
      hub = StoreHubEndpoint.fromJson(Map<String, Object?>.from(rawHub));
    }
    try {
      return StoreConfig(
        storeId: storeId,
        deviceId: deviceId,
        topology: topology,
        role: role,
        hub: hub,
        updatedAt: updatedAt,
      );
    } on ArgumentError catch (error) {
      throw FormatException('invalid store config: ${error.message}');
    }
  }
}
