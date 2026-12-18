import 'dart:convert';
import 'dart:math';

import 'device_identity.dart';

/// 配对失败的错误类别。
enum PairingErrorCode {
  malformed,
  unsupportedVersion,
  expired,
  selfPairing,
  storeMismatch,
  invalidSignature,
}

/// 配对邀请签名串前缀。
const String pairingInviteSigningPrefix = 'wpt-pair-invite-v1';

/// 配对邀请签名所覆盖的规范串。
String pairingInviteSigningMessage({
  required String storeId,
  required String deviceId,
  required String deviceName,
  required String publicKey,
  required List<String> addresses,
  required String issuedAt,
  required String expiresAt,
  required String nonce,
}) {
  return '$pairingInviteSigningPrefix:${jsonEncode(<Object?>[storeId, deviceId, deviceName, publicKey, addresses, issuedAt, expiresAt, nonce])}';
}

/// 配对流程中的可读错误。
final class PairingException implements Exception {
  const PairingException(this.code, this.message);

  final PairingErrorCode code;
  final String message;

  @override
  String toString() => message;
}

/// 配对二维码载荷。
///
/// 一条配对邀请包含发起方的店铺 ID、设备 ID、设备名称、公钥、可尝试的
/// 局域网地址与有效期。编码格式为 `wpt-pair:1:<base64url(JSON)>`，
/// 既适合二维码扫码，也便于在摄像头不可用时手工粘贴。
final class PairingInvite {
  const PairingInvite({
    required this.storeId,
    required this.deviceId,
    required this.deviceName,
    required this.publicKey,
    required this.addresses,
    required this.issuedAt,
    required this.expiresAt,
    required this.nonce,
    this.signature,
  });

  /// 协议前缀。
  static const String scheme = 'wpt-pair';

  /// 当前载荷版本。
  static const int version = 1;

  /// 默认有效期。
  static const Duration defaultTtl = Duration(minutes: 10);

  /// 创建一条新的配对邀请。
  factory PairingInvite.create({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
    Duration ttl = defaultTtl,
    DateTime? now,
    String? nonce,
    Random? random,
  }) {
    final DateTime issuedAt = (now ?? DateTime.now()).toUtc();
    return PairingInvite(
      storeId: storeId,
      deviceId: identity.deviceId,
      deviceName: identity.displayName,
      publicKey: identity.keyPair.publicKey,
      addresses: List<String>.unmodifiable(addresses),
      issuedAt: issuedAt,
      expiresAt: issuedAt.add(ttl),
      nonce: nonce ?? _createNonce(random),
    );
  }

  /// 创建带 Ed25519 签名挑战的配对邀请。
  ///
  /// 签名覆盖除签名本身外的全部字段（含一次性 [nonce]），扫码方可用
  /// [publicKey] 验证发起方确实持有对应私钥。
  static Future<PairingInvite> createSigned({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
    Duration ttl = defaultTtl,
    DateTime? now,
    String? nonce,
    Random? random,
  }) async {
    final PairingInvite unsigned = PairingInvite.create(
      identity: identity,
      storeId: storeId,
      addresses: addresses,
      ttl: ttl,
      now: now,
      nonce: nonce,
      random: random,
    );
    final String signature = await identity.keyPair.sign(
      utf8.encode(unsigned.signingMessage),
    );
    return unsigned.withSignature(signature);
  }

  /// 发起方店铺 ID。
  final String storeId;

  /// 发起方设备 ID。
  final String deviceId;

  /// 发起方设备名称。
  final String deviceName;

  /// 发起方 Ed25519 公钥（base64url）。
  final String publicKey;

  /// 发起方可尝试的 `host:port` 地址列表。
  final List<String> addresses;

  /// 签发时间（UTC）。
  final DateTime issuedAt;

  /// 到期时间（UTC）。
  final DateTime expiresAt;

  /// 一次性随机数，避免重复使用同一配对码。
  final String nonce;

  /// 发起方对 [signingMessage] 的 Ed25519 签名（base64url）；旧版邀请为 null。
  final String? signature;

  /// 是否携带签名。
  bool get hasSignature => signature != null && signature!.isNotEmpty;

  /// 签名所覆盖的规范串。
  String get signingMessage => pairingInviteSigningMessage(
    storeId: storeId,
    deviceId: deviceId,
    deviceName: deviceName,
    publicKey: publicKey,
    addresses: addresses,
    issuedAt: issuedAt.toUtc().toIso8601String(),
    expiresAt: expiresAt.toUtc().toIso8601String(),
    nonce: nonce,
  );

  /// 校验发起方签名；未携带签名或签名不匹配时返回 false。
  Future<bool> verifySignature() async {
    final String? value = signature;
    if (value == null || value.isEmpty) {
      return false;
    }
    return verifyDeviceSignature(
      publicKey: publicKey,
      message: utf8.encode(signingMessage),
      signature: value,
    );
  }

  /// 校验发起方签名，失败时抛出 [PairingErrorCode.invalidSignature]。
  Future<void> validateSignature() async {
    if (!await verifySignature()) {
      throw const PairingException(
        PairingErrorCode.invalidSignature,
        '配对码签名校验失败，可能被伪造',
      );
    }
  }

  /// 返回附带 [signature] 的邀请副本。
  PairingInvite withSignature(String signature) {
    return PairingInvite(
      storeId: storeId,
      deviceId: deviceId,
      deviceName: deviceName,
      publicKey: publicKey,
      addresses: addresses,
      issuedAt: issuedAt,
      expiresAt: expiresAt,
      nonce: nonce,
      signature: signature,
    );
  }

  /// 是否已过期。
  bool isExpired(DateTime now) => !now.isBefore(expiresAt);

  /// 编码为可放入二维码的字符串。
  String encode() =>
      '$scheme:$version:${base64Url.encode(utf8.encode(jsonEncode(toJson())))}';

  /// 校验该邀请能否用于本机配对。
  ///
  /// 校验顺序：自身配对、店铺不匹配、过期。失败时抛出
  /// [PairingException]，其 [PairingException.code] 便于界面区分提示。
  void validate({
    required String localDeviceId,
    required String localStoreId,
    DateTime? now,
  }) {
    if (deviceId == localDeviceId) {
      throw const PairingException(PairingErrorCode.selfPairing, '不能与本机配对');
    }
    if (storeId != localStoreId) {
      throw PairingException(
        PairingErrorCode.storeMismatch,
        '配对码属于其他店铺（$storeId）',
      );
    }
    if (isExpired((now ?? DateTime.now()).toUtc())) {
      throw const PairingException(PairingErrorCode.expired, '配对码已过期，请对方重新生成');
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'store_id': storeId,
    'device_id': deviceId,
    'device_name': deviceName,
    'public_key': publicKey,
    'addresses': addresses,
    'issued_at': issuedAt.toIso8601String(),
    'expires_at': expiresAt.toIso8601String(),
    'nonce': nonce,
    if (signature != null) 'signature': signature,
  };

  /// 解析二维码或粘贴文本中的配对邀请。
  static PairingInvite parse(String raw) {
    final String trimmed = raw.trim();
    final List<String> parts = trimmed.split(':');
    if (parts.length != 3 || parts[0] != scheme) {
      throw const PairingException(PairingErrorCode.malformed, '不是有效的旺铺通配对码');
    }
    final int? rawVersion = int.tryParse(parts[1]);
    if (rawVersion == null || rawVersion != version) {
      throw PairingException(
        PairingErrorCode.unsupportedVersion,
        '不支持的配对码版本：${parts[1]}',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(base64Url.decode(parts[2])));
    } on FormatException {
      throw const PairingException(PairingErrorCode.malformed, '配对码内容损坏，请重新扫码');
    }
    if (decoded is! Map) {
      throw const PairingException(PairingErrorCode.malformed, '配对码内容格式不正确');
    }
    return PairingInvite.fromJson(Map<String, Object?>.from(decoded));
  }

  /// 从 JSON 映射构造邀请，字段缺失或类型错误时抛出 [PairingException]。
  factory PairingInvite.fromJson(Map<String, Object?> json) {
    final Object? rawVersion = json['version'];
    if (rawVersion is int && rawVersion != version) {
      throw PairingException(
        PairingErrorCode.unsupportedVersion,
        '不支持的配对码版本：$rawVersion',
      );
    }
    final String? storeId = _readString(json, 'store_id');
    final String? deviceId = _readString(json, 'device_id');
    final String? deviceName = _readString(json, 'device_name');
    final String? publicKey = _readString(json, 'public_key');
    final String? nonce = _readString(json, 'nonce');
    final String? signature = _readString(json, 'signature');
    final DateTime? issuedAt = _readDate(json, 'issued_at');
    final DateTime? expiresAt = _readDate(json, 'expires_at');
    final Object? rawAddresses = json['addresses'];
    if (storeId == null ||
        deviceId == null ||
        deviceName == null ||
        publicKey == null ||
        nonce == null ||
        issuedAt == null ||
        expiresAt == null ||
        rawAddresses is! List) {
      throw const PairingException(PairingErrorCode.malformed, '配对码缺少必要字段');
    }
    final List<String> addresses = <String>[];
    for (final Object? address in rawAddresses) {
      if (address is! String || address.trim().isEmpty) {
        throw const PairingException(PairingErrorCode.malformed, '配对码地址格式不正确');
      }
      addresses.add(address.trim());
    }
    if (expiresAt.isBefore(issuedAt)) {
      throw const PairingException(PairingErrorCode.malformed, '配对码有效期不合法');
    }
    return PairingInvite(
      storeId: storeId,
      deviceId: deviceId,
      deviceName: deviceName,
      publicKey: publicKey,
      addresses: List<String>.unmodifiable(addresses),
      issuedAt: issuedAt,
      expiresAt: expiresAt,
      nonce: nonce,
      signature: signature,
    );
  }

  static String? _readString(Map<String, Object?> json, String key) {
    final Object? value = json[key];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  static DateTime? _readDate(Map<String, Object?> json, String key) {
    final Object? value = json[key];
    if (value is! String) {
      return null;
    }
    return DateTime.tryParse(value)?.toUtc();
  }
}

String _createNonce(Random? random) {
  final Random source = random ?? Random.secure();
  final List<int> bytes = List<int>.generate(
    16,
    (_) => source.nextInt(256),
    growable: false,
  );
  return base64UrlEncode(bytes);
}
