import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_info.dart';

/// 执行平台命令的函数类型，便于测试设备型号采集。
typedef DeviceModelCommandRunner =
    ProcessResult Function(String executable, List<String> arguments);

/// 尽力读取设备型号；平台不支持或读取失败时返回 null。
String? readDeviceModel({
  String? platform,
  DeviceModelCommandRunner? commandRunner,
}) {
  final String os = platform ?? Platform.operatingSystem;
  final DeviceModelCommandRunner runner =
      commandRunner ??
      (String executable, List<String> arguments) =>
          Process.runSync(executable, arguments);
  try {
    return switch (os) {
      'android' => _parseDeviceModel(
        runner('getprop', <String>['ro.product.model']),
      ),
      'windows' => _parseDeviceModel(
        runner('powershell', <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          '(Get-CimInstance Win32_ComputerSystem).Model',
        ]),
      ),
      _ => null,
    };
  } on Object {
    return null;
  }
}

String? _parseDeviceModel(ProcessResult result) {
  if (result.exitCode != 0) {
    return null;
  }
  final String value = '${result.stdout}'.trim();
  return value.isEmpty ? null : value;
}

/// 设备与运行环境信息，用于设置页展示。
@immutable
class DeviceInfo {
  const DeviceInfo({
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.processorCount,
    required this.dartVersion,
    this.deviceModel,
  });

  factory DeviceInfo.current({DeviceModelCommandRunner? commandRunner}) {
    return DeviceInfo(
      appVersion: AppInfo.version,
      platform: Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      processorCount: Platform.numberOfProcessors,
      dartVersion: Platform.version,
      deviceModel: readDeviceModel(commandRunner: commandRunner),
    );
  }

  final String appVersion;
  final String platform;
  final String osVersion;
  final int processorCount;
  final String dartVersion;

  /// 设备型号；平台无法获取时为 null。
  final String? deviceModel;

  /// 设备型号展示值；平台无法获取时为「未知」。
  String get deviceModelLabel {
    final String? value = deviceModel?.trim();
    return value == null || value.isEmpty ? '未知' : value;
  }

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
