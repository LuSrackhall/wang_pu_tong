import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Android 更新平台桥接异常（含原生通道未实现的安全降级）。
class AndroidUpdateBridgeException implements Exception {
  const AndroidUpdateBridgeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 设备网络状态（由 Android `getNetworkStatus` 通道提供）。
class UpdateNetworkStatus {
  const UpdateNetworkStatus({
    required this.connected,
    required this.isWifi,
    required this.isMetered,
  });

  final bool connected;
  final bool isWifi;
  final bool isMetered;

  /// 仅 Wi-Fi 且非计费网络可用于闲时自动下载（BR-010 / AC-007）。
  bool get isUnmeteredWifi => connected && isWifi && !isMetered;

  static UpdateNetworkStatus fromMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      throw const AndroidUpdateBridgeException('网络状态返回格式无效');
    }
    return UpdateNetworkStatus(
      connected: raw['connected'] == true,
      isWifi: raw['isWifi'] == true,
      isMetered: raw['isMetered'] == true,
    );
  }
}

/// Android 安装结果状态（与 Kotlin `onInstallResult` 回调约定一致）。
enum AndroidInstallStatus { success, failure, canceled, pendingUserAction }

/// Android 安装结果回调内容。
class AndroidInstallResult {
  const AndroidInstallResult({
    required this.status,
    this.message = '',
    this.signatureConflict = false,
  });

  final AndroidInstallStatus status;
  final String message;
  final bool signatureConflict;

  bool get isTerminal => status != AndroidInstallStatus.pendingUserAction;

  static AndroidInstallResult fromMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      throw const AndroidUpdateBridgeException('安装结果返回格式无效');
    }
    final Object? statusCode = raw['status'];
    final AndroidInstallStatus status;
    switch (statusCode) {
      case 'success':
        status = AndroidInstallStatus.success;
      case 'failure':
        status = AndroidInstallStatus.failure;
      case 'canceled':
        status = AndroidInstallStatus.canceled;
      case 'pending_user_action':
        status = AndroidInstallStatus.pendingUserAction;
      default:
        throw AndroidUpdateBridgeException('未知安装结果状态：$statusCode');
    }
    final String message = raw['message'] as String? ?? '';
    return AndroidInstallResult(
      status: status,
      message: message,
      signatureConflict:
          raw['signatureConflict'] == true ||
          message.contains('signature_conflict'),
    );
  }
}

/// Android 更新平台桥（MethodChannel `wangputong/android_update`）。
///
/// Kotlin 侧实现见 UpdateBridge.kt；原生方法缺失时以
/// [AndroidUpdateBridgeException] 安全降级，绝不崩溃。
class AndroidUpdateBridge {
  AndroidUpdateBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'wangputong/android_update';

  final MethodChannel _channel;
  final StreamController<AndroidInstallResult> _installResultController =
      StreamController<AndroidInstallResult>.broadcast();
  bool _installResultHandlerInstalled = false;

  Future<List<String>> getDeviceAbis() async {
    final Object? raw = await _invoke('getDeviceAbis');
    if (raw is! List) {
      throw const AndroidUpdateBridgeException('设备 ABI 返回格式无效');
    }
    return raw.whereType<String>().toList(growable: false);
  }

  Future<UpdateNetworkStatus> getNetworkStatus() async {
    return UpdateNetworkStatus.fromMap(await _invoke('getNetworkStatus'));
  }

  Future<String> getApkSignerSha256(String path) async {
    final Object? raw = await _invoke('getApkSignerSha256', <String, Object?>{
      'path': path,
    });
    if (raw is! String) {
      throw const AndroidUpdateBridgeException('APK 签名指纹返回格式无效');
    }
    return raw;
  }

  Future<bool> getInstallPermissionStatus() async {
    final Object? raw = await _invoke('getInstallPermissionStatus');
    if (raw is! bool) {
      throw const AndroidUpdateBridgeException('安装权限状态返回格式无效');
    }
    return raw;
  }

  Future<bool> openInstallPermissionSettings() async {
    final Object? raw = await _invoke('openInstallPermissionSettings');
    if (raw is! bool) {
      throw const AndroidUpdateBridgeException('打开安装权限设置返回格式无效');
    }
    return raw;
  }

  Future<int> getApkVersionCode(String path) async {
    final Object? raw = await _invoke('getApkVersionCode', <String, Object?>{
      'path': path,
    });
    if (raw is! int) {
      throw const AndroidUpdateBridgeException('APK 版本号返回格式无效');
    }
    return raw;
  }

  Future<int> getCurrentVersionCode() async {
    final Object? raw = await _invoke('getCurrentVersionCode');
    if (raw is! int) {
      throw const AndroidUpdateBridgeException('当前版本号返回格式无效');
    }
    return raw;
  }

  Future<void> installApk(String path) async {
    await _invoke('installApk', <String, Object?>{'path': path});
  }

  Stream<AndroidInstallResult> get onInstallResult {
    _ensureInstallResultHandler();
    return _installResultController.stream;
  }

  void _ensureInstallResultHandler() {
    if (_installResultHandlerInstalled) {
      return;
    }
    _installResultHandlerInstalled = true;
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onInstallResult') {
      try {
        _installResultController.add(
          AndroidInstallResult.fromMap(call.arguments),
        );
      } on AndroidUpdateBridgeException {
        // 格式无效的安装结果回调直接忽略。
      }
    }
    return null;
  }

  void dispose() {
    _installResultController.close();
    if (_installResultHandlerInstalled) {
      _installResultHandlerInstalled = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      throw AndroidUpdateBridgeException('Android 更新通道 $method 未实现');
    } on PlatformException catch (error) {
      throw AndroidUpdateBridgeException(
        'Android 更新通道 $method 调用失败：${error.message ?? error.code}',
      );
    }
  }
}

final androidUpdateBridgeProvider = Provider<AndroidUpdateBridge>(
  (Ref ref) => AndroidUpdateBridge(),
);
