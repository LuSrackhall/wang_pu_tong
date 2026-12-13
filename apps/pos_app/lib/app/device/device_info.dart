import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_info.dart';

/// 执行平台命令的函数类型，便于测试设备型号采集。
typedef DeviceModelCommandRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// 尽力读取设备型号；平台不支持、读取失败或超时时返回 null。
Future<String?> readDeviceModel({
  String? platform,
  DeviceModelCommandRunner? commandRunner,
}) async {
  final String os = platform ?? Platform.operatingSystem;
  final DeviceModelCommandRunner runner =
      commandRunner ??
      (String executable, List<String> arguments) =>
          Process.run(executable, arguments);
  try {
    return switch (os) {
      'android' => _parseDeviceModel(
        await _runWithTimeout(runner, 'getprop', <String>['ro.product.model']),
      ),
      'windows' => _parseDeviceModel(
        await _runWithTimeout(runner, 'powershell', <String>[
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

/// 平台命令有界等待，避免命令挂起时阻塞反馈诊断采集。
Future<ProcessResult> _runWithTimeout(
  DeviceModelCommandRunner runner,
  String executable,
  List<String> arguments,
) {
  return runner(executable, arguments).timeout(const Duration(seconds: 2));
}

String? _parseDeviceModel(ProcessResult? result) {
  if (result == null || result.exitCode != 0) {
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

  /// 异步读取设备信息，避免在界面首帧同步执行平台命令。
  static Future<DeviceInfo> load({
    String? platform,
    DeviceModelCommandRunner? commandRunner,
  }) async {
    final String os = platform ?? Platform.operatingSystem;
    final String? deviceModel = await readDeviceModel(
      platform: os,
      commandRunner: commandRunner,
    );
    return DeviceInfo(
      appVersion: AppInfo.version,
      platform: os,
      osVersion: Platform.operatingSystemVersion,
      processorCount: Platform.numberOfProcessors,
      dartVersion: Platform.version,
      deviceModel: deviceModel,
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

final deviceInfoProvider = FutureProvider<DeviceInfo>(
  (Ref ref) => DeviceInfo.load(),
);
