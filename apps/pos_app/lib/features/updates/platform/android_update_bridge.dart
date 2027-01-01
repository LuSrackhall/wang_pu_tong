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

/// Android 更新平台桥（MethodChannel `wangputong/android_update`）。
///
/// Kotlin 侧通道实现归 WI-04；本类仅声明/封装 DW3/DW4 共用的方法签名，
/// 原生方法缺失时以 [AndroidUpdateBridgeException] 安全降级，绝不崩溃。
class AndroidUpdateBridge {
  AndroidUpdateBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'wangputong/android_update';

  final MethodChannel _channel;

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
