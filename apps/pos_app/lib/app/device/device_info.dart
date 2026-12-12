import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_info.dart';

/// 设备与运行环境信息，用于设置页展示。
@immutable
class DeviceInfo {
  const DeviceInfo({
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.processorCount,
    required this.dartVersion,
  });

  factory DeviceInfo.current() {
    return DeviceInfo(
      appVersion: AppInfo.version,
      platform: Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      processorCount: Platform.numberOfProcessors,
      dartVersion: Platform.version,
    );
  }

  final String appVersion;
  final String platform;
  final String osVersion;
  final int processorCount;
  final String dartVersion;

  String get platformLabel {
    return switch (platform) {
      'android' => 'Android',
      'ios' => 'iOS',
      'macos' => 'macOS',
      'windows' => 'Windows',
      'linux' => 'Linux',
      'ohos' => 'HarmonyOS',
      _ => platform,
    };
  }
}

final deviceInfoProvider = Provider<DeviceInfo>((ref) => DeviceInfo.current());
