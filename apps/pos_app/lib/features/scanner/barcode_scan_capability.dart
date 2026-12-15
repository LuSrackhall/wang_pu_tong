import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform/hardware_providers.dart';
import '../../platform/hardware_settings.dart';

/// 当前平台可用的扫码能力。
enum BarcodeScanCapability { camera, hardwareScanner, none }

/// 平台能力判定所依赖的平台信号。
class BarcodeScanPlatform {
  const BarcodeScanPlatform({
    this.isAndroid = false,
    this.isWindows = false,
    this.isHarmonyOS = false,
    this.harmonyScanKitAvailable = false,
  });

  final bool isAndroid;
  final bool isWindows;
  final bool isHarmonyOS;
  final bool harmonyScanKitAvailable;
}

/// 当前运行平台的平台信号；测试可覆盖。
final barcodeScanPlatformProvider = Provider<BarcodeScanPlatform>((Ref ref) {
  if (kIsWeb) {
    return const BarcodeScanPlatform();
  }
  return BarcodeScanPlatform(
    isAndroid: Platform.isAndroid,
    isWindows: Platform.isWindows,
    isHarmonyOS: Platform.operatingSystem == 'ohos',
  );
});

/// 按当前平台与外设配置派生的扫码能力。
final barcodeScanCapabilityProvider = Provider<BarcodeScanCapability>((
  Ref ref,
) {
  final BarcodeScanPlatform platform = ref.watch(barcodeScanPlatformProvider);
  final HardwareSettings settings = ref.watch(hardwareSettingsProvider);
  return resolveBarcodeScanCapability(
    isAndroid: platform.isAndroid,
    isWindows: platform.isWindows,
    scannerMode: settings.scannerMode,
    isHarmonyOS: platform.isHarmonyOS,
    harmonyScanKitAvailable: platform.harmonyScanKitAvailable,
  );
});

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
