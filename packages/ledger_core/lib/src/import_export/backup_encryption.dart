import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// 加密备份信封的格式标识。
const String encryptedBackupFormat = 'wang_pu_tong_encrypted_backup';

/// 当前加密备份信封版本。
const int encryptedBackupVersion = 1;

/// 加密备份的密钥派生算法名。
const String encryptedBackupKdfName = 'pbkdf2-hmac-sha256';

/// 默认 PBKDF2-HMAC-SHA256 迭代次数。
const int encryptedBackupDefaultIterations = 120000;

/// 加密备份读取、解密或校验失败。
final class EncryptedBackupException implements Exception {
  const EncryptedBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 加密备份文件的外层信封。
///
/// 账本导出包原文（UTF-8 JSON）经 AES-256-GCM 加密；密钥由用户口令经
/// PBKDF2-HMAC-SHA256 派生。信封只包含算法参数、盐与密文，不含明文。
final class EncryptedBackupEnvelope {
  const EncryptedBackupEnvelope({
    required this.iterations,
    required this.salt,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
  });

  /// PBKDF2 迭代次数。
  final int iterations;

  /// PBKDF2 盐（随机字节）。
  final Uint8List salt;

  /// AES-GCM nonce（随机字节）。
  final Uint8List nonce;

  /// AES-GCM 密文。
  final Uint8List ciphertext;

  /// AES-GCM 认证标签。
  final Uint8List mac;

  /// 用 [passphrase] 加密 [content]，返回可写入文件的信封文本。
  static Future<String> encrypt(
    String content, {
    required String passphrase,
    int iterations = encryptedBackupDefaultIterations,
    Random? random,
  }) async {
    if (passphrase.isEmpty) {
      throw const EncryptedBackupException('备份密码不能为空');
    }
    if (iterations <= 0) {
      throw ArgumentError.value(iterations, 'iterations', 'must be positive');
    }
    final Random source = random ?? Random.secure();
    final Uint8List salt = Uint8List.fromList(
      List<int>.generate(16, (_) => source.nextInt(256), growable: false),
    );
    final Uint8List nonce = Uint8List.fromList(
      List<int>.generate(12, (_) => source.nextInt(256), growable: false),
    );
    final SecretKey key = await _deriveKey(passphrase, salt, iterations);
    final SecretBox box = await AesGcm.with256bits().encrypt(
      utf8.encode(content),
      secretKey: key,
      nonce: nonce,
    );
    return EncryptedBackupEnvelope(
      iterations: iterations,
      salt: salt,
      nonce: nonce,
      ciphertext: Uint8List.fromList(box.cipherText),
      mac: Uint8List.fromList(box.mac.bytes),
    ).encode();
  }

  /// 用 [passphrase] 解密并返回原文；口令错误或密文被改动时抛异常。
  Future<String> decrypt(String passphrase) async {
    if (passphrase.isEmpty) {
      throw const EncryptedBackupException('请输入备份密码');
    }
    final SecretKey key = await _deriveKey(passphrase, salt, iterations);
    try {
      final List<int> clear = await AesGcm.with256bits().decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
      );
      return utf8.decode(clear);
    } on SecretBoxAuthenticationError {
      throw const EncryptedBackupException('备份密码错误或文件已损坏');
    } on FormatException {
      throw const EncryptedBackupException('备份文件内容损坏');
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'format': encryptedBackupFormat,
    'version': encryptedBackupVersion,
    'kdf': encryptedBackupKdfName,
    'iterations': iterations,
    'salt': base64UrlEncode(salt),
    'nonce': base64UrlEncode(nonce),
    'ciphertext': base64UrlEncode(ciphertext),
    'mac': base64UrlEncode(mac),
  };

  /// 序列化为可写入备份文件的 JSON 文本。
  String encode() => jsonEncode(toJson());

  /// 从 JSON 映射解析信封并做基本字段校验。
  factory EncryptedBackupEnvelope.fromJson(Map<String, Object?> json) {
    if (json['format'] != encryptedBackupFormat) {
      throw const EncryptedBackupException('不是加密备份文件');
    }
    if (json['version'] != encryptedBackupVersion) {
      throw const EncryptedBackupException('不支持的加密备份版本');
    }
    if (json['kdf'] != encryptedBackupKdfName) {
      throw const EncryptedBackupException('不支持的加密备份密钥派生算法');
    }
    final Object? rawIterations = json['iterations'];
    final Object? rawSalt = json['salt'];
    final Object? rawNonce = json['nonce'];
    final Object? rawCiphertext = json['ciphertext'];
    final Object? rawMac = json['mac'];
    if (rawIterations is! int ||
        rawIterations <= 0 ||
        rawSalt is! String ||
        rawNonce is! String ||
        rawCiphertext is! String ||
        rawMac is! String) {
      throw const EncryptedBackupException('加密备份文件字段不完整');
    }
    final Uint8List salt;
    final Uint8List nonce;
    final Uint8List ciphertext;
    final Uint8List mac;
    try {
      salt = Uint8List.fromList(base64Url.decode(rawSalt));
      nonce = Uint8List.fromList(base64Url.decode(rawNonce));
      ciphertext = Uint8List.fromList(base64Url.decode(rawCiphertext));
      mac = Uint8List.fromList(base64Url.decode(rawMac));
    } on FormatException {
      throw const EncryptedBackupException('加密备份文件编码不正确');
    }
    if (salt.isEmpty || nonce.length != 12 || mac.length != 16) {
      throw const EncryptedBackupException('加密备份文件参数不合法');
    }
    return EncryptedBackupEnvelope(
      iterations: rawIterations,
      salt: salt,
      nonce: nonce,
      ciphertext: ciphertext,
      mac: mac,
    );
  }
}

/// 判断文本是否为加密备份信封。
bool isEncryptedBackupContent(String content) {
  try {
    final Object? decoded = jsonDecode(content);
    return decoded is Map && decoded['format'] == encryptedBackupFormat;
  } on FormatException {
    return false;
  }
}

/// 解析并解密加密备份信封文本，返回原始导出包 JSON 文本。
Future<String> decryptBackupContent(
  String content, {
  required String passphrase,
}) async {
  final Object? decoded;
  try {
    decoded = jsonDecode(content);
  } on FormatException catch (error) {
    throw EncryptedBackupException('加密备份文件不是有效 JSON：${error.message}');
  }
  if (decoded is! Map) {
    throw const EncryptedBackupException('加密备份文件格式不正确');
  }
  return EncryptedBackupEnvelope.fromJson(
    Map<String, Object?>.from(decoded),
  ).decrypt(passphrase);
}

/// 若 [content] 是加密信封则用 [passphrase] 解密，否则原样返回。
Future<String> decryptBackupContentIfNeeded(
  String content, {
  String? passphrase,
}) async {
  if (!isEncryptedBackupContent(content)) {
    return content;
  }
  if (passphrase == null || passphrase.isEmpty) {
    throw const EncryptedBackupException('该备份文件已加密，请输入备份密码');
  }
  return decryptBackupContent(content, passphrase: passphrase);
}

Future<SecretKey> _deriveKey(
  String passphrase,
  List<int> salt,
  int iterations,
) {
  return Pbkdf2.hmacSha256(
    iterations: iterations,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(passphrase)), nonce: salt);
}
