import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'hardware_settings.dart';

/// 外设配置持久化接口，便于测试注入内存实现。
abstract class HardwareSettingsStore {
  Future<HardwareSettings> read();

  Future<void> write(HardwareSettings settings);
}

/// 以应用支持目录下的 JSON 文件持久化外设配置。
class FileHardwareSettingsStore implements HardwareSettingsStore {
  FileHardwareSettingsStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  static const String relativePath = 'hardware/hardware_settings.json';

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final Directory directory = await _directoryProvider();
    final File file = File('${directory.path}/$relativePath');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<HardwareSettings> read() async {
    final File file = await _file();
    if (!await file.exists()) {
      return HardwareSettings.defaults();
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        return HardwareSettings.fromJson(decoded);
      }
    } on FormatException {
      // 损坏的配置文件回退默认值，不阻塞应用启动。
    }
    return HardwareSettings.defaults();
  }

  @override
  Future<void> write(HardwareSettings settings) async {
    final File file = await _file();
    await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
  }
}
