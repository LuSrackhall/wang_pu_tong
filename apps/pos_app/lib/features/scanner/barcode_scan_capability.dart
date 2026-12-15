import '../../platform/hardware_settings.dart';

/// 当前平台可用的扫码能力。
enum BarcodeScanCapability { camera, hardwareScanner, none }

/// 按平台与扫码枪设置解析扫码能力。
BarcodeScanCapability resolveBarcodeScanCapability({
  required bool isAndroid,
  required bool isWindows,
  required ScannerMode scannerMode,
  bool isHarmonyOS = false,
  bool harmonyScanKitAvailable = false,
}) {
  if (isAndroid) {
    return BarcodeScanCapability.camera;
  }
  if (isWindows) {
    return scannerMode == ScannerMode.disabled
        ? BarcodeScanCapability.none
        : BarcodeScanCapability.hardwareScanner;
  }
  if (isHarmonyOS && harmonyScanKitAvailable) {
    return BarcodeScanCapability.camera;
  }
  return BarcodeScanCapability.none;
}
