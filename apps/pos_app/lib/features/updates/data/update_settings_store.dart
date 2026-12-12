import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/update_channel.dart';

/// 应用更新偏好。
class UpdateSettings {
  const UpdateSettings({required this.channel});

  final UpdateChannel channel;

  Map<String, Object?> toJson() => <String, Object?>{'channel': channel.code};

  factory UpdateSettings.fromJson(Map<String, Object?> json) {
    return UpdateSettings(
      channel:
          UpdateChannel.fromCode(json['channel'] as String?) ??
          UpdateChannel.buildDefault,
    );
  }

  static UpdateSettings defaults() =>
      UpdateSettings(channel: UpdateChannel.buildDefault);
}

/// 更新偏好本地存储接口，便于测试注入内存实现。
abstract class UpdateSettingsStore {
  Future<UpdateSettings> read();

  Future<void> write(UpdateSettings settings);
}

/// 以应用支持目录下的 JSON 文件持久化更新渠道。
class FileUpdateSettingsStore implements UpdateSettingsStore {
  FileUpdateSettingsStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  /// 相对应用支持目录的存储路径。
  static const String relativePath = 'updates/update_settings.json';

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final Directory directory = await _directoryProvider();
    final File file = File('${directory.path}/$relativePath');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<UpdateSettings> read() async {
    final File file = await _file();
    if (!await file.exists()) {
      return UpdateSettings.defaults();
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        return UpdateSettings.fromJson(decoded);
      }
    } on FormatException {
      // 损坏的偏好文件回退到默认渠道，不阻塞应用启动。
    }
    return UpdateSettings.defaults();
  }

  @override
  Future<void> write(UpdateSettings settings) async {
    final File file = await _file();
    await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
  }
}
