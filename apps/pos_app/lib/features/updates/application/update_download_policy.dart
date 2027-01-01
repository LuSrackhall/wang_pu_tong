import '../application/update_busy_gate.dart';
import '../platform/android_update_bridge.dart';

/// 闲时自动下载判定（BR-010 / AC-007 / OQ-022 / plan-review F2）。
///
/// 仅 Android、前台闲时（UpdateBusyGate）且 Wi-Fi 非计费网络才允许自动下载；
/// 每次下载前复检（RK-05），不弹询问对话框（OQ-027）。
class UpdateDownloadPolicy {
  const UpdateDownloadPolicy({this.isAndroid});

  final bool? isAndroid;

  bool shouldAutoDownload({
    required bool isIdleNow,
    required UpdateNetworkStatus? networkStatus,
    required bool isInstalling,
  }) {
    if (isAndroid == false || isInstalling) {
      return false;
    }
    return isIdleNow && (networkStatus?.isUnmeteredWifi ?? false);
  }
}
