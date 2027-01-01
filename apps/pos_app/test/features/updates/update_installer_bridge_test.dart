import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

class _FakeMethodChannel extends MethodChannel {
  _FakeMethodChannel(this.handler) : super(AndroidUpdateBridge.channelName);

  final Future<Object?> Function(String method, Object? arguments) handler;
  Future<dynamic> Function(MethodCall call)? methodCallHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    return await handler(method, arguments) as T?;
  }

  @override
  void setMethodCallHandler(
    Future<dynamic> Function(MethodCall call)? handler,
  ) {
    methodCallHandler = handler;
  }
}

void main() {
  group('AndroidUpdateBridge 安装/权限/版本号通道（BR-024 / AC-027 / AC-013）', () {
    test('getInstallPermissionStatus 返回布尔权限状态', () async {
      final _FakeMethodChannel channel = _FakeMethodChannel((
        String method,
        Object? arguments,
      ) async {
        expect(method, 'getInstallPermissionStatus');
        return true;
      });
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(channel: channel);
      expect(await bridge.getInstallPermissionStatus(), isTrue);

      final AndroidUpdateBridge deniedBridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          return false;
        }),
      );
      expect(await deniedBridge.getInstallPermissionStatus(), isFalse);
    });

    test('openInstallPermissionSettings 返回是否已拉起系统设置', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          expect(method, 'openInstallPermissionSettings');
          return true;
        }),
      );
      expect(await bridge.openInstallPermissionSettings(), isTrue);
    });

    test('getApkVersionCode 传 path 并解析 int', () async {
      Object? seen;
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          expect(method, 'getApkVersionCode');
          seen = arguments;
          return 42;
        }),
      );
      expect(await bridge.getApkVersionCode('/tmp/app.apk'), 42);
      expect((seen as Map<Object?, Object?>)['path'], '/tmp/app.apk');
    });

    test('getCurrentVersionCode 返回当前 versionCode', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          expect(method, 'getCurrentVersionCode');
          return 7;
        }),
      );
      expect(await bridge.getCurrentVersionCode(), 7);
    });

    test('installApk 传 path 给原生 installApk', () async {
      Object? seen;
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          expect(method, 'installApk');
          seen = arguments;
          return null;
        }),
      );
      await bridge.installApk('/tmp/app.apk');
      expect((seen as Map<Object?, Object?>)['path'], '/tmp/app.apk');
    });

    test(
      'onInstallResult 流解析 success/failure/canceled/pending_user_action',
      () async {
        final _FakeMethodChannel channel = _FakeMethodChannel((
          String method,
          Object? arguments,
        ) async {
          return null;
        });
        final AndroidUpdateBridge bridge = AndroidUpdateBridge(
          channel: channel,
        );
        final List<AndroidInstallResult> received = <AndroidInstallResult>[];
        final StreamSubscription<AndroidInstallResult> subscription = bridge
            .onInstallResult
            .listen(received.add);
        addTearDown(subscription.cancel);

        expect(channel.methodCallHandler, isNotNull);
        final Map<String, Object?> payloads = <String, Object?>{
          'success': <String, Object?>{'status': 'success', 'message': 'ok'},
          'failure': <String, Object?>{
            'status': 'failure',
            'message': 'INSTALL_FAILED_UPDATE_INCOMPATIBLE signature_conflict',
          },
          'canceled': <String, Object?>{'status': 'canceled', 'message': ''},
          'pending_user_action': <String, Object?>{
            'status': 'pending_user_action',
            'message': 'waiting',
          },
        };
        for (final Object? payload in payloads.values) {
          await channel.methodCallHandler!(
            MethodCall('onInstallResult', payload),
          );
        }
        await Future<void>.delayed(Duration.zero);

        expect(received, hasLength(4));
        expect(received[0].status, AndroidInstallStatus.success);
        expect(received[1].status, AndroidInstallStatus.failure);
        expect(received[1].signatureConflict, isTrue);
        expect(received[2].status, AndroidInstallStatus.canceled);
        expect(received[3].status, AndroidInstallStatus.pendingUserAction);
        expect(received[3].isTerminal, isFalse);
      },
    );

    test('AndroidInstallResult.fromMap 未知状态抛 AndroidUpdateBridgeException', () {
      expect(
        () => AndroidInstallResult.fromMap(<String, Object?>{'status': 'wat'}),
        throwsA(isA<AndroidUpdateBridgeException>()),
      );
    });

    test('新通道方法缺失时转 AndroidUpdateBridgeException 安全降级', () async {
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(
        channel: _FakeMethodChannel((String method, Object? arguments) async {
          throw MissingPluginException();
        }),
      );
      await expectLater(
        bridge.getInstallPermissionStatus(),
        throwsA(isA<AndroidUpdateBridgeException>()),
      );
      await expectLater(
        bridge.getCurrentVersionCode(),
        throwsA(isA<AndroidUpdateBridgeException>()),
      );
    });
  });
}
