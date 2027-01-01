import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

const String _sha =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

const List<String> _bridgeMethods = <String>[
  'getDeviceAbis',
  'getNetworkStatus',
  'getInstallPermissionStatus',
  'openInstallPermissionSettings',
  'getApkVersionCode',
  'getApkSignerSha256',
  'getCurrentVersionCode',
  'installApk',
];

class _RecordingMethodChannel extends MethodChannel {
  _RecordingMethodChannel(this.responses)
    : super(AndroidUpdateBridge.channelName);

  final Object? Function(String method, Object? arguments) responses;
  final List<String> calledMethods = <String>[];
  final Map<String, Object?> argumentsByMethod = <String, Object?>{};
  Future<dynamic> Function(MethodCall call)? methodCallHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    calledMethods.add(method);
    argumentsByMethod[method] = arguments;
    return responses(method, arguments) as T?;
  }

  @override
  void setMethodCallHandler(
    Future<dynamic> Function(MethodCall call)? handler,
  ) {
    methodCallHandler = handler;
  }
}

void main() {
  group('AndroidUpdateBridge 8 通道方法分派（BR-024 / AC-027）', () {
    test('频道名与 8 个方法全部映射到原生 MethodChannel 并正确解析返回', () async {
      final _RecordingMethodChannel channel = _RecordingMethodChannel((
        String method,
        Object? arguments,
      ) {
        switch (method) {
          case 'getDeviceAbis':
            return <String>['arm64-v8a', 'armeabi-v7a'];
          case 'getNetworkStatus':
            return <String, Object?>{
              'connected': true,
              'isWifi': true,
              'isMetered': false,
            };
          case 'getInstallPermissionStatus':
            return true;
          case 'openInstallPermissionSettings':
            return true;
          case 'getApkVersionCode':
            return 42;
          case 'getApkSignerSha256':
            return _sha;
          case 'getCurrentVersionCode':
            return 7;
          case 'installApk':
            return null;
          default:
            throw StateError('未预期的通道方法：$method');
        }
      });
      final AndroidUpdateBridge bridge = AndroidUpdateBridge(channel: channel);
      addTearDown(bridge.dispose);

      expect(AndroidUpdateBridge.channelName, 'wangputong/android_update');
      expect(channel.name, 'wangputong/android_update');

      expect(await bridge.getDeviceAbis(), <String>[
        'arm64-v8a',
        'armeabi-v7a',
      ]);
      final UpdateNetworkStatus network = await bridge.getNetworkStatus();
      expect(network.connected, isTrue);
      expect(network.isWifi, isTrue);
      expect(network.isMetered, isFalse);
      expect(network.isUnmeteredWifi, isTrue);
      expect(await bridge.getInstallPermissionStatus(), isTrue);
      expect(await bridge.openInstallPermissionSettings(), isTrue);
      expect(await bridge.getApkVersionCode('/tmp/app.apk'), 42);
      expect(await bridge.getApkSignerSha256('/tmp/app.apk'), _sha);
      expect(await bridge.getCurrentVersionCode(), 7);
      await bridge.installApk('/tmp/app.apk');

      expect(channel.calledMethods, _bridgeMethods);
      Map<Object?, Object?> argsOf(String method) =>
          channel.argumentsByMethod[method]! as Map<Object?, Object?>;
      expect(argsOf('getApkVersionCode')['path'], '/tmp/app.apk');
      expect(argsOf('getApkSignerSha256')['path'], '/tmp/app.apk');
      expect(argsOf('installApk')['path'], '/tmp/app.apk');
    });

    test('网络状态格式异常与 onInstallResult 未知状态抛 AndroidUpdateBridgeException', () {
      expect(
        () => UpdateNetworkStatus.fromMap('invalid'),
        throwsA(isA<AndroidUpdateBridgeException>()),
      );
      expect(
        () => AndroidInstallResult.fromMap(<String, Object?>{'status': 'wat'}),
        throwsA(isA<AndroidUpdateBridgeException>()),
      );
    });

    test('Kotlin UpdateBridge 以 wangputong/android_update 注册并实现 8 个方法', () {
      final String mainActivity = File(
        'android/app/src/main/kotlin/dev/wangputong/pos_app/MainActivity.kt',
      ).readAsStringSync();
      final String updateBridge = File(
        'android/app/src/main/kotlin/dev/wangputong/pos_app/UpdateBridge.kt',
      ).readAsStringSync();
      final String updateInstaller = File(
        'android/app/src/main/kotlin/dev/wangputong/pos_app/UpdateInstaller.kt',
      ).readAsStringSync();

      expect(mainActivity.contains('wangputong/backup_saf'), isTrue);
      expect(mainActivity.contains('wangputong/android_update'), isTrue);
      expect(mainActivity.contains('UpdateBridge('), isTrue);
      expect(mainActivity.contains('setMethodCallHandler(bridge)'), isTrue);
      for (final String method in _bridgeMethods) {
        expect(
          updateBridge.contains('"$method"'),
          isTrue,
          reason: 'UpdateBridge.kt 缺少通道方法 $method',
        );
      }
      expect(
        updateInstaller.contains('PackageInstaller.SessionParams'),
        isTrue,
      );
      expect(updateInstaller.contains('MODE_FULL_INSTALL'), isTrue);
      expect(updateInstaller.contains('createSession'), isTrue);
      expect(updateInstaller.contains('openWrite'), isTrue);
      expect(updateInstaller.contains('STATUS_PENDING_USER_ACTION'), isTrue);
      expect(updateInstaller.contains('STATUS_SUCCESS'), isTrue);
      expect(updateInstaller.contains('onInstallResult'), isTrue);
    });
  });
}
