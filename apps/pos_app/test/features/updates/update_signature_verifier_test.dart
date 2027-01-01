import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_signature_verifier.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

class _FakeMethodChannel extends MethodChannel {
  _FakeMethodChannel(this.handler) : super(AndroidUpdateBridge.channelName);

  final Future<Object?> Function(String method, Object? arguments) handler;

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    return await handler(method, arguments) as T?;
  }
}

void main() {
  const String sha =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  group('UpdateSignatureVerifier（BR-013 / AC-011 / OQ-011）', () {
    test('指纹一致（忽略冒号与大小写）时校验通过', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          expect(method, 'getApkSignerSha256');
          expect(
            (arguments as Map<Object?, Object?>)['path'],
            '/tmp/app-arm64-v8a-release.apk',
          );
          return sha.toUpperCase().replaceAllMapped(
            RegExp(r'..'),
            (Match m) => '${m.group(0)}:',
          );
        }),
      );
      final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
        bridge: bridge,
        expectedSha256: sha.toUpperCase(),
      );
      await expectLater(
        verifier.verify('/tmp/app-arm64-v8a-release.apk'),
        completes,
      );
    });

    test('指纹不一致时拒绝并抛出 UpdateException', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel(
          (String method, Object? arguments) async =>
              List<String>.filled(64, 'f').join(),
        ),
      );
      final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
        bridge: bridge,
        expectedSha256: sha,
      );
      await expectLater(
        verifier.verify('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            allOf(contains('签名证书指纹不一致'), contains('旧 debug 包'), contains('备份')),
          ),
        ),
      );
    });

    test('指纹不一致提示旧 debug 包需备份后卸载重装、不能直接覆盖', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel(
          (String method, Object? arguments) async =>
              List<String>.filled(64, 'f').join(),
        ),
      );
      final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
        bridge: bridge,
        expectedSha256: sha,
      );
      await expectLater(
        verifier.verify('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            allOf(
              contains('当前安装包与设备签名不一致'),
              contains('请先备份数据后卸载重装'),
              contains('不能直接覆盖安装'),
            ),
          ),
        ),
      );
    });

    test('未配置 GC_ANDROID_CERT_SHA256 时 fail-closed', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel(
          (String method, Object? arguments) async => sha,
        ),
      );
      final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
        bridge: bridge,
        expectedSha256: '',
      );
      await expectLater(
        verifier.verify('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('未配置'),
          ),
        ),
      );
    });

    test('读取指纹失败（原生通道异常）时 fail-closed', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          throw PlatformException(code: 'SIGNATURE_ERROR', message: 'bad apk');
        }),
      );
      final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
        bridge: bridge,
        expectedSha256: sha,
      );
      await expectLater(
        verifier.verify('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('读取 APK 签名证书指纹失败'),
          ),
        ),
      );
    });
  });
}
