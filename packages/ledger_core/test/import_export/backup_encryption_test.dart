import 'dart:convert';
import 'dart:typed_data';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  const String sample = '{"manifest":{"store_id":"store-1"},"events":[]}';

  test('加密后可用正确口令还原原文且不泄露明文', () async {
    final String encrypted = await EncryptedBackupEnvelope.encrypt(
      sample,
      passphrase: '正确的口令',
      iterations: 1000,
    );

    expect(isEncryptedBackupContent(encrypted), isTrue);
    expect(encrypted, isNot(contains('store-1')));
    expect(await decryptBackupContent(encrypted, passphrase: '正确的口令'), sample);
  });

  test('错误口令解密失败', () async {
    final String encrypted = await EncryptedBackupEnvelope.encrypt(
      sample,
      passphrase: '正确的口令',
      iterations: 1000,
    );

    await expectLater(
      decryptBackupContent(encrypted, passphrase: '错误的口令'),
      throwsA(isA<EncryptedBackupException>()),
    );
  });

  test('篡改密文会被认证标签拒绝', () async {
    final String encrypted = await EncryptedBackupEnvelope.encrypt(
      sample,
      passphrase: '口令',
      iterations: 1000,
    );
    final Map<String, Object?> json = Map<String, Object?>.from(
      jsonDecode(encrypted) as Map,
    );
    final Uint8List ciphertext = base64Url.decode(
      json['ciphertext']! as String,
    );
    ciphertext[0] = ciphertext[0] ^ 0x01;
    json['ciphertext'] = base64UrlEncode(ciphertext);

    await expectLater(
      decryptBackupContent(jsonEncode(json), passphrase: '口令'),
      throwsA(isA<EncryptedBackupException>()),
    );
  });

  test('信封包含格式版本与 KDF 参数', () async {
    final String encrypted = await EncryptedBackupEnvelope.encrypt(
      sample,
      passphrase: '口令',
      iterations: 1000,
    );
    final Map<String, Object?> json = Map<String, Object?>.from(
      jsonDecode(encrypted) as Map,
    );

    expect(json['format'], encryptedBackupFormat);
    expect(json['version'], encryptedBackupVersion);
    expect(json['kdf'], encryptedBackupKdfName);
    expect(json['iterations'], 1000);
    expect(json['salt'], isA<String>());
    expect(json['nonce'], isA<String>());
    expect(json['ciphertext'], isA<String>());
    expect(json['mac'], isA<String>());
  });

  test('未加密文本原样返回，加密文本缺口令时报错', () async {
    expect(await decryptBackupContentIfNeeded(sample), sample);
    final String encrypted = await EncryptedBackupEnvelope.encrypt(
      sample,
      passphrase: '口令',
      iterations: 1000,
    );

    await expectLater(
      decryptBackupContentIfNeeded(encrypted),
      throwsA(isA<EncryptedBackupException>()),
    );
  });
}
