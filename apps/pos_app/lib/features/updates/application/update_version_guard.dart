import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/android_update_bridge.dart';
import 'update_service.dart';

/// 防降级校验（BR-022 / AC-020 / EX-022 / OQ-014）。
///
/// 读取目标 APK 的 versionCode 与当前应用 versionCode 比较：`<=` 当前版本
/// 一律拒绝安装；版本号无效或读取失败同样 fail-closed。
class UpdateVersionGuard {
  UpdateVersionGuard({AndroidUpdateBridge? bridge}) : _bridge = bridge;

  final AndroidUpdateBridge? _bridge;

  Future<void> ensureNotDowngrade(String apkPath) async {
    final AndroidUpdateBridge bridge = _bridge ?? AndroidUpdateBridge();
    final int apkVersionCode;
    try {
      apkVersionCode = await bridge.getApkVersionCode(apkPath);
    } on AndroidUpdateBridgeException catch (error) {
      throw UpdateException('读取安装包版本号失败，已阻止降级安装：$error');
    }
    if (apkVersionCode <= 0) {
      throw UpdateException('安装包版本号无效（$apkVersionCode），已阻止降级安装');
    }
    final int currentVersionCode;
    try {
      currentVersionCode = await bridge.getCurrentVersionCode();
    } on AndroidUpdateBridgeException catch (error) {
      throw UpdateException('读取当前版本号失败，已阻止降级安装：$error');
    }
    if (currentVersionCode <= 0) {
      throw UpdateException('当前版本号无效（$currentVersionCode），已阻止降级安装');
    }
    if (apkVersionCode <= currentVersionCode) {
      throw UpdateException(
        '安装包版本号（$apkVersionCode）不高于当前版本（$currentVersionCode），已阻止降级安装',
      );
    }
  }
}

final updateVersionGuardProvider = Provider<UpdateVersionGuard>((Ref ref) {
  return UpdateVersionGuard(bridge: ref.watch(androidUpdateBridgeProvider));
});
