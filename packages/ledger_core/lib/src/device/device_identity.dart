import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// Ed25519 私钥种子长度（字节）。
const int deviceKeySeedLength = 32;

/// 设备身份密钥对（Ed25519）。
///
/// 私钥以 base64url 编码的 32 字节种子保存；公钥以 base64url 编码的
/// Ed25519 公钥保存。配对二维码携带公钥，后续同步协议可用它验证设备
/// 签名，避免把设备身份建立在可伪造的自报字段上。
final class DeviceKeyPair {
  const DeviceKeyPair({required this.privateKey, required this.publicKey});

  /// 生成新的随机密钥对。
  static Future<DeviceKeyPair> generate({Random? random}) {
    final Random source = random ?? Random.secure();
    final List<int> seed = List<int>.generate(
      deviceKeySeedLength,
      (_) => source.nextInt(256),
      growable: false,
    );
    return fromPrivateKey(seed);
  }

  /// 从 32 字节私钥种子恢复密钥对。
  static Future<DeviceKeyPair> fromPrivateKey(List<int> seed) async {
    if (seed.length != deviceKeySeedLength) {
      throw ArgumentError.value(
        seed.length,
        'seed',
        'must be $deviceKeySeedLength bytes',
      );
    }
    final SimpleKeyPair keyPair = await Ed25519().newKeyPairFromSeed(seed);
    final SimplePublicKey publicKey = await keyPair.extractPublicKey();
    return DeviceKeyPair(
      privateKey: base64UrlEncode(seed),
      publicKey: base64UrlEncode(publicKey.bytes),
    );
  }

  /// base64url 编码的 32 字节私钥种子。
  final String privateKey;

  /// base64url 编码的 Ed25519 公钥。
  final String publicKey;

  /// 解码后的私钥种子。
  Uint8List get privateKeyBytes => base64Url.decode(privateKey);

  /// 解码后的公钥字节。
  Uint8List get publicKeyBytes => base64Url.decode(publicKey);

  /// 使用本机私钥对 [message] 做 Ed25519 签名，返回 base64url 签名。
  Future<String> sign(List<int> message) async {
    final SimpleKeyPair keyPair = await Ed25519().newKeyPairFromSeed(
      privateKeyBytes,
    );
    final Signature signature = await Ed25519().sign(message, keyPair: keyPair);
    return base64UrlEncode(signature.bytes);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'private_key': privateKey,
    'public_key': publicKey,
  };

  factory DeviceKeyPair.fromJson(Map<String, Object?> json) {
    final Object? privateKey = json['private_key'];
    final Object? publicKey = json['public_key'];
    if (privateKey is! String || privateKey.isEmpty) {
      throw const FormatException('private_key must be a non-empty string');
    }
    if (publicKey is! String || publicKey.isEmpty) {
      throw const FormatException('public_key must be a non-empty string');
    }
    final Uint8List privateBytes;
    final Uint8List publicBytes;
    try {
      privateBytes = base64Url.decode(privateKey);
      publicBytes = base64Url.decode(publicKey);
    } on FormatException {
      throw const FormatException('device keys must be base64url encoded');
    }
    if (privateBytes.length != deviceKeySeedLength) {
      throw const FormatException('private_key must decode to 32 bytes');
    }
    if (publicBytes.isEmpty) {
      throw const FormatException('public_key must not be empty');
    }
    return DeviceKeyPair(privateKey: privateKey, publicKey: publicKey);
  }
}

/// 本机设备身份：稳定设备 ID、显示名称与密钥对。
final class DeviceIdentity {
  const DeviceIdentity({
    required this.deviceId,
    required this.displayName,
    required this.keyPair,
    required this.createdAt,
  });

  /// 创建设备身份。
  ///
  /// [deviceId] 省略时生成 UUIDv7；通常复用账本已有的 `device_id`，
  /// 保证事件、同步与配对使用同一个设备标识。
  static Future<DeviceIdentity> create({
    String? deviceId,
    String? displayName,
    DeviceKeyPair? keyPair,
    DateTime? now,
  }) async {
    final String resolvedId = (deviceId == null || deviceId.trim().isEmpty)
        ? _uuid.v7()
        : deviceId.trim();
    final String resolvedName =
        (displayName == null || displayName.trim().isEmpty)
        ? _defaultDisplayName(resolvedId)
        : displayName.trim();
    final DeviceKeyPair resolvedKeyPair =
        keyPair ?? await DeviceKeyPair.generate();
    return DeviceIdentity(
      deviceId: resolvedId,
      displayName: resolvedName,
      keyPair: resolvedKeyPair,
      createdAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  /// 账本与同步使用的设备 ID。
  final String deviceId;

  /// 界面上展示的设备名称。
  final String displayName;

  /// 设备密钥对。
  final DeviceKeyPair keyPair;

  /// 身份创建时间（UTC）。
  final DateTime createdAt;

  /// 适合界面展示的短设备 ID。
  String get shortDeviceId =>
      deviceId.length <= 8 ? deviceId : deviceId.substring(0, 8);

  /// 仅替换显示名称，密钥与创建时间保持不变。
  DeviceIdentity copyWith({String? displayName}) {
    return DeviceIdentity(
      deviceId: deviceId,
      displayName: displayName ?? this.displayName,
      keyPair: keyPair,
      createdAt: createdAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'display_name': displayName,
    'key_pair': keyPair.toJson(),
    'created_at': createdAt.toIso8601String(),
  };

  factory DeviceIdentity.fromJson(Map<String, Object?> json) {
    final Object? deviceId = json['device_id'];
    final Object? displayName = json['display_name'];
    final Object? keyPairJson = json['key_pair'];
    final Object? createdAt = json['created_at'];
    if (deviceId is! String || deviceId.trim().isEmpty) {
      throw const FormatException('device_id must be a non-empty string');
    }
    if (displayName is! String || displayName.trim().isEmpty) {
      throw const FormatException('display_name must be a non-empty string');
    }
    if (keyPairJson is! Map) {
      throw const FormatException('key_pair must be a map');
    }
    if (createdAt is! String) {
      throw const FormatException('created_at must be an ISO-8601 string');
    }
    final DateTime? parsedCreatedAt = DateTime.tryParse(createdAt);
    if (parsedCreatedAt == null) {
      throw const FormatException('created_at must be an ISO-8601 string');
    }
    return DeviceIdentity(
      deviceId: deviceId,
      displayName: displayName,
      keyPair: DeviceKeyPair.fromJson(Map<String, Object?>.from(keyPairJson)),
      createdAt: parsedCreatedAt.toUtc(),
    );
  }
}

String _defaultDisplayName(String deviceId) {
  final String suffix = deviceId.length <= 4
      ? deviceId
      : deviceId.substring(deviceId.length - 4);
  return '设备-$suffix';
}

/// 使用 [publicKey]（base64url）验证 [message] 的 Ed25519 [signature]
/// （base64url）。签名或公钥格式损坏时返回 false。
Future<bool> verifyDeviceSignature({
  required String publicKey,
  required List<int> message,
  required String signature,
}) async {
  try {
    final SimplePublicKey key = SimplePublicKey(
      base64Url.decode(publicKey),
      type: KeyPairType.ed25519,
    );
    return await Ed25519().verify(
      message,
      signature: Signature(base64Url.decode(signature), publicKey: key),
    );
  } on Object {
    return false;
  }
}
