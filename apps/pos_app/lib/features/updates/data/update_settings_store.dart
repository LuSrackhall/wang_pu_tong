import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/update_channel.dart';

/// 应用更新偏好。
class UpdateSettings {
  const UpdateSettings({
    required this.channel,
    this.autoCheckEnabled = true,
    this.autoCheckIntervalHours = 24,
    this.startupDelaySeconds = 15,
    this.snoozedUntil,
    this.ignoredTag,
    this.lastAutoCheckAt,
    this.lastInstallResult,
    this.unknownSourcesGuideShown = false,
  });

  final UpdateChannel channel;
  final bool autoCheckEnabled;
  final int autoCheckIntervalHours;
  final int startupDelaySeconds;
  final DateTime? snoozedUntil;
  final String? ignoredTag;
  final DateTime? lastAutoCheckAt;

  /// 安装结果（供 WI-04 写入），结构为 `{status, tag, message, at}`。
  final Map<String, dynamic>? lastInstallResult;
  final bool unknownSourcesGuideShown;

  UpdateSettings copyWith({
    UpdateChannel? channel,
    bool? autoCheckEnabled,
    int? autoCheckIntervalHours,
    int? startupDelaySeconds,
    DateTime? snoozedUntil,
    String? ignoredTag,
    DateTime? lastAutoCheckAt,
    Map<String, dynamic>? lastInstallResult,
    bool? unknownSourcesGuideShown,
    bool clearSnoozedUntil = false,
    bool clearIgnoredTag = false,
    bool clearLastInstallResult = false,
  }) {
    return UpdateSettings(
      channel: channel ?? this.channel,
      autoCheckEnabled: autoCheckEnabled ?? this.autoCheckEnabled,
      autoCheckIntervalHours:
          autoCheckIntervalHours ?? this.autoCheckIntervalHours,
      startupDelaySeconds: startupDelaySeconds ?? this.startupDelaySeconds,
      snoozedUntil: clearSnoozedUntil
          ? null
          : (snoozedUntil ?? this.snoozedUntil),
      ignoredTag: clearIgnoredTag ? null : (ignoredTag ?? this.ignoredTag),
      lastAutoCheckAt: lastAutoCheckAt ?? this.lastAutoCheckAt,
      lastInstallResult: clearLastInstallResult
          ? null
          : (lastInstallResult ?? this.lastInstallResult),
      unknownSourcesGuideShown:
          unknownSourcesGuideShown ?? this.unknownSourcesGuideShown,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'channel': channel.code,
    'autoCheckEnabled': autoCheckEnabled,
    'autoCheckIntervalHours': autoCheckIntervalHours,
    'startupDelaySeconds': startupDelaySeconds,
    'snoozedUntil': snoozedUntil?.toIso8601String(),
    'ignoredTag': ignoredTag,
    'lastAutoCheckAt': lastAutoCheckAt?.toIso8601String(),
    'lastInstallResult': lastInstallResult == null
        ? null
        : Map<String, dynamic>.from(lastInstallResult!),
    'unknownSourcesGuideShown': unknownSourcesGuideShown,
  };

  factory UpdateSettings.fromJson(Map<String, Object?> json) {
    final Object? rawInstallResult = json['lastInstallResult'];
    final String? ignoredTagRaw = json['ignoredTag'] as String?;
    return UpdateSettings(
      channel:
          UpdateChannel.fromCode(json['channel'] as String?) ??
          UpdateChannel.buildDefault,
      autoCheckEnabled: json['autoCheckEnabled'] as bool? ?? true,
      autoCheckIntervalHours:
          (json['autoCheckIntervalHours'] as num?)?.toInt() ?? 24,
      startupDelaySeconds: (json['startupDelaySeconds'] as num?)?.toInt() ?? 15,
      snoozedUntil: _parseDateTime(json['snoozedUntil']),
      ignoredTag: ignoredTagRaw == null || ignoredTagRaw.trim().isEmpty
          ? null
          : ignoredTagRaw,
      lastAutoCheckAt: _parseDateTime(json['lastAutoCheckAt']),
      lastInstallResult: rawInstallResult is Map
          ? rawInstallResult.map(
              (Object? key, Object? value) =>
                  MapEntry<String, dynamic>('$key', value),
            )
          : null,
      unknownSourcesGuideShown:
          json['unknownSourcesGuideShown'] as bool? ?? false,
    );
  }

  static DateTime? _parseDateTime(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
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
