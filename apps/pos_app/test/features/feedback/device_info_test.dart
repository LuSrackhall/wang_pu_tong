import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/app_info.dart';
import 'package:pos_app/app/device/device_info.dart';

void main() {
  test('AppInfo 暴露构建元数据字段', () {
    expect(AppInfo.buildCommit, isA<String>());
    expect(AppInfo.buildTimestamp, isA<String>());
  });

  group('readDeviceModel', () {
    test('Android 通过 getprop 采集设备型号', () {
      final String? model = readDeviceModel(
        platform: 'android',
        commandRunner: (String executable, List<String> arguments) {
          expect(executable, 'getprop');
          expect(arguments, <String>['ro.product.model']);
          return ProcessResult(1, 0, 'Pixel 7\n', '');
        },
      );

      expect(model, 'Pixel 7');
    });

    test('Windows 通过 PowerShell 采集设备型号', () {
      final String? model = readDeviceModel(
        platform: 'windows',
        commandRunner: (String executable, List<String> arguments) {
          expect(executable, 'powershell');
          expect(
            arguments,
            contains('(Get-CimInstance Win32_ComputerSystem).Model'),
          );
          return ProcessResult(1, 0, 'ThinkPad X1\n', '');
        },
      );

      expect(model, 'ThinkPad X1');
    });

    test('不支持平台或读取失败时返回 null', () {
      expect(
        readDeviceModel(
          platform: 'linux',
          commandRunner: (String executable, List<String> arguments) =>
              throw StateError('must not run'),
        ),
        isNull,
      );
      expect(
        readDeviceModel(
          platform: 'android',
          commandRunner: (String executable, List<String> arguments) =>
              ProcessResult(1, 1, '', 'error'),
        ),
        isNull,
      );
      expect(
        readDeviceModel(
          platform: 'windows',
          commandRunner: (String executable, List<String> arguments) =>
              throw const ProcessException('powershell', <String>[]),
        ),
        isNull,
      );
      expect(
        readDeviceModel(
          platform: 'android',
          commandRunner: (String executable, List<String> arguments) =>
              ProcessResult(1, 0, '  \n', ''),
        ),
        isNull,
      );
    });
  });

  test('DeviceInfo 在型号未知时降级为「未知」', () {
    const DeviceInfo info = DeviceInfo(
      appVersion: '0.1.0+1',
      platform: 'android',
      osVersion: 'Android 15',
      processorCount: 8,
      dartVersion: 'Dart 3.9',
    );

    expect(info.deviceModelLabel, '未知');

    const DeviceInfo known = DeviceInfo(
      appVersion: '0.1.0+1',
      platform: 'windows',
      osVersion: 'Windows 11',
      processorCount: 16,
      dartVersion: 'Dart 3.9',
      deviceModel: 'ThinkPad X1',
    );
    expect(known.deviceModelLabel, 'ThinkPad X1');
  });
}
