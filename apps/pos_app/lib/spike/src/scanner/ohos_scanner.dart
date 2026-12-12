import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ScannerException implements Exception {
  ScannerException(this.message);

  final String message;

  @override
  String toString() => message;
}

const MethodChannel _ohosScannerChannel = MethodChannel(
  'wangputong/spike/scanner',
);

/// Invokes a HarmonyOS Scan Kit implementation registered on the native side.
///
/// The ArkTS side of this channel is documented in
/// docs/spikes/phase0-flutter-oh.md. Until it is registered, a
/// [MissingPluginException] is surfaced to the UI instead of crashing.
Future<String?> scanWithOhosScanKit() async {
  try {
    return await _ohosScannerChannel.invokeMethod<String>('scanBarcode');
  } on MissingPluginException {
    throw ScannerException(
      '鸿蒙扫码插件未注册，请按 docs/spikes/phase0-flutter-oh.md 接入 '
      'SpikeScanPlugin（@kit.ScanKit）。',
    );
  } on PlatformException catch (error) {
    throw ScannerException('鸿蒙扫码失败：${error.message ?? error.code}');
  }
}

bool get isOhos => !kIsWeb && Platform.operatingSystem == 'ohos';
