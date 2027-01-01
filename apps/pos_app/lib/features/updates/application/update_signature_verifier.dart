import '../platform/android_update_bridge.dart';
import 'update_service.dart';

/// APK 签名证书指纹校验（BR-013 / AC-011 / OQ-011 / RK-03）。
///
/// 构建期注入 `GC_ANDROID_CERT_SHA256`（固定 upload keystore 证书 DER SHA-256）。
/// 未配置或读取指纹失败时 fail-closed，拒绝自动安装校验。
class UpdateSignatureVerifier {
  UpdateSignatureVerifier({AndroidUpdateBridge? bridge, String? expectedSha256})
    : _bridge = bridge ?? AndroidUpdateBridge(),
      _expectedSha256 =
          expectedSha256 ??
          const String.fromEnvironment('GC_ANDROID_CERT_SHA256');

  final AndroidUpdateBridge _bridge;
  final String _expectedSha256;

  static String normalizeSha256(String value) {
    return value.replaceAll(':', '').trim().toLowerCase();
  }

  Future<void> verify(String apkPath) async {
    final String expected = normalizeSha256(_expectedSha256);
    if (expected.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
      throw const UpdateException('未配置有效的 GC_ANDROID_CERT_SHA256，拒绝安装');
    }
    final String actual;
    try {
      actual = normalizeSha256(await _bridge.getApkSignerSha256(apkPath));
    } on AndroidUpdateBridgeException catch (error) {
      throw UpdateException('读取 APK 签名证书指纹失败，拒绝安装：$error');
    }
    if (actual != expected) {
      throw const UpdateException(
        '当前安装包与设备签名不一致：可能为签名不一致的旧 debug 包，请先备份数据后卸载重装，不能直接覆盖安装'
        '（APK 签名证书指纹不一致）',
      );
    }
  }
}
