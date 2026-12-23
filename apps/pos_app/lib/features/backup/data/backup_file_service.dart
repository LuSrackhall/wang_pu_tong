import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// 系统文件服务 Provider；报表导出等场景可复用同一分享能力。
final backupFileServiceProvider = Provider<BackupFileService>(
  (Ref ref) => SystemBackupFileService(),
);

/// 系统文件对话框在超时时间内未完成时的提示错误。
final class SystemFilePickerTimeout implements Exception {
  const SystemFilePickerTimeout(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 用户取消系统文件选择对话框时抛出的错误。
final class BackupPickerCancelled implements Exception {
  const BackupPickerCancelled([this.message = '已取消选择文件']);

  final String message;

  @override
  String toString() => message;
}

/// 备份文件读写、缓存或分享失败时抛出的可提示错误。
final class BackupFileServiceException implements Exception {
  const BackupFileServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 最近可导入的备份文件条目。
class RecentBackupFile {
  const RecentBackupFile({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
  });

  final String path;
  final String fileName;
  final DateTime modifiedAt;
}

/// 取路径中的文件名部分（basename），不包含目录，兼容 `/` 与 `\` 分隔符。
///
/// Android SAF 返回的 `content://` URI 最后一个路径段可能经过 URI 编码
/// （如 `primary%3ADownload%2Ffoo.wptbak`），先解码再取真实文件名。
String backupFileBaseName(String path) {
  if (path.startsWith('content://')) {
    final String segment = path.split('/').last;
    String decoded = segment;
    try {
      decoded = Uri.decodeComponent(segment);
    } on FormatException {
      decoded = segment;
    } on ArgumentError {
      decoded = segment;
    }
    final int separator = decoded.lastIndexOf(RegExp(r'[/\\:]'));
    return separator < 0 ? decoded : decoded.substring(separator + 1);
  }
  final String normalized = path.replaceAll('\\', '/');
  final int slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

/// 备份文件读写与系统分享抽象，便于测试注入内存实现。
abstract class BackupFileService {
  /// 把导出内容保存为文件，返回最终文件路径。
  Future<String> saveExport(String suggestedName, String content);

  /// 把导出内容写入指定路径，返回该路径。
  Future<String> saveExportToPath(String path, String content);

  /// 选择要导入的备份文件，返回文件路径；取消时抛出 [BackupPickerCancelled]。
  Future<String?> pickImportFile();

  /// 列出最近可导入的备份文件（按修改时间倒序，最多 5 条）。
  Future<List<RecentBackupFile>> listRecentBackups();

  /// 读取指定路径的文本内容。
  Future<String> readFile(String path);

  /// 通过系统分享面板分享文件。
  Future<void> shareFile(String path);
}

/// 基于 file_selector 与 share_plus 的生产实现。
///
/// Android 的 file_selector_android 未实现 getSaveLocation/getSavePath（会抛
/// UnimplementedError: getSavePath() has not been implemented.），此时回退到
/// 应用文档目录下的 [backupDirectoryName] 子目录，返回路径供界面展示与分享。
///
/// 原生对话框没有响应时，[filePickerTimeout] 后抛出 [SystemFilePickerTimeout]，
/// 让界面从静默等待中恢复；对话框本身仍需用户手动关闭或取消。
class SystemBackupFileService implements BackupFileService {
  SystemBackupFileService({
    this.filePickerTimeout = const Duration(seconds: 30),
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider;

  /// Android Storage Access Framework 保存的 MethodChannel 名。
  static const String androidSafChannelName = 'wangputong/backup_saf';

  static const MethodChannel androidSafChannel = MethodChannel(
    androidSafChannelName,
  );

  /// 回退保存目录名：应用文档目录下的备份子目录。
  static const String backupDirectoryName = 'wang_pu_tong_backups';

  /// 原生文件对话框无响应时停止等待的时长。
  final Duration filePickerTimeout;

  final Future<Directory> Function()? _directoryProvider;

  /// 本次会话通过 Android SAF 保存成功的文件（供「最近备份」列表使用）。
  final List<RecentBackupFile> _safRecentFiles = <RecentBackupFile>[];

  Future<Directory> _appBackupDirectory() async {
    final Future<Directory> Function() provider =
        _directoryProvider ?? getApplicationDocumentsDirectory;
    final Directory base = await provider();
    final Directory directory = Directory(
      '${base.path}${Platform.pathSeparator}$backupDirectoryName',
    );
    if (!directory.existsSync()) {
      directory.createSync(recursive: true);
    }
    return directory;
  }

  bool _isContentUri(String path) => path.startsWith('content://');

  Future<T> _withPickerTimeout<T>(Future<T> Function() picker) async {
    final Completer<Object?> done = Completer<Object?>();
    final Future<T> pending = picker();
    unawaited(
      pending.then(
        (T _) => done.complete(),
        onError: (Object _, StackTrace _) => done.complete(),
      ),
    );
    final Timer timer = Timer(filePickerTimeout, () {
      if (!done.isCompleted) {
        done.complete(TimeoutException('系统文件对话框等待超时'));
      }
    });
    try {
      final Object? timeout = await done.future;
      if (timeout is TimeoutException) {
        throw timeout;
      }
      return await pending;
    } finally {
      timer.cancel();
    }
  }

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _saveExportWithAndroidSaf(suggestedName, content);
    }
    final FileSaveLocation? location;
    try {
      location = await _withPickerTimeout(
        () => getSaveLocation(suggestedName: suggestedName),
      );
    } on UnimplementedError {
      return _saveExportToAppDirectory(suggestedName, content);
    } on TimeoutException {
      throw const SystemFilePickerTimeout('系统保存对话框等待超时');
    }
    if (location == null) {
      throw const BackupPickerCancelled();
    }
    final XFile file = XFile.fromData(
      utf8.encode(content),
      name: suggestedName,
      mimeType: 'application/json',
    );
    await file.saveTo(location.path);
    return location.path;
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    final File file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return path;
  }

  Future<String> _saveExportWithAndroidSaf(
    String suggestedName,
    String content,
  ) async {
    try {
      final String? path = await androidSafChannel.invokeMethod<String>(
        'saveExport',
        <String, String>{'suggestedName': suggestedName, 'content': content},
      );
      if (path == null) {
        throw const BackupPickerCancelled();
      }
      _safRecentFiles.add(
        RecentBackupFile(
          path: path,
          fileName: backupFileBaseName(path),
          modifiedAt: DateTime.now(),
        ),
      );
      return path;
    } on MissingPluginException {
      return _saveExportToAppDirectory(suggestedName, content);
    } on PlatformException catch (error) {
      throw BackupFileServiceException('保存备份失败：${error.message ?? error.code}');
    }
  }

  Future<String> _saveExportToAppDirectory(
    String suggestedName,
    String content,
  ) async {
    final Directory directory = await _appBackupDirectory();
    final File file = File(
      '${directory.path}${Platform.pathSeparator}$suggestedName',
    );
    file.writeAsStringSync(content, flush: true);
    return file.path;
  }

  @override
  Future<String?> pickImportFile() async {
    final XFile? file;
    try {
      file = await _withPickerTimeout(
        () => openFile(
          acceptedTypeGroups: <XTypeGroup>[
            const XTypeGroup(
              label: '店铺数据备份 / 商品档案包',
              extensions: <String>['json', 'csv', 'wptbak'],
            ),
          ],
        ),
      );
    } on TimeoutException {
      throw const SystemFilePickerTimeout('系统文件选择对话框等待超时');
    }
    if (file == null) {
      throw const BackupPickerCancelled();
    }
    return file.path;
  }

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async {
    final List<RecentBackupFile> entries = <RecentBackupFile>[
      ..._safRecentFiles,
    ];
    try {
      final Future<Directory> Function() provider =
          _directoryProvider ?? getApplicationDocumentsDirectory;
      final Directory base = await provider();
      final Directory directory = Directory(
        '${base.path}${Platform.pathSeparator}$backupDirectoryName',
      );
      if (directory.existsSync()) {
        for (final FileSystemEntity entity in directory.listSync()) {
          if (entity is! File) {
            continue;
          }
          entries.add(
            RecentBackupFile(
              path: entity.path,
              fileName: backupFileBaseName(entity.path),
              modifiedAt: entity.statSync().modified,
            ),
          );
        }
      }
    } catch (_) {
      // 读取目录失败时只返回已记录的 SAF 文件（通常为空列表）。
    }
    entries.sort(
      (RecentBackupFile left, RecentBackupFile right) =>
          right.modifiedAt.compareTo(left.modifiedAt),
    );
    final List<RecentBackupFile> recent = <RecentBackupFile>[];
    final Set<String> seen = <String>{};
    for (final RecentBackupFile entry in entries) {
      if (!seen.add(entry.path)) {
        continue;
      }
      recent.add(entry);
      if (recent.length == 5) {
        break;
      }
    }
    return recent;
  }

  @override
  Future<String> readFile(String path) async {
    if (_isContentUri(path)) {
      final String? content;
      try {
        content = await androidSafChannel.invokeMethod<String>(
          'readExportUri',
          <String, String>{'uri': path},
        );
      } on MissingPluginException {
        throw const BackupFileServiceException('读取备份文件失败：当前设备不支持系统文件读取');
      } on PlatformException catch (error) {
        throw BackupFileServiceException(
          '读取备份文件失败：${error.message ?? error.code}',
        );
      }
      if (content == null) {
        throw const BackupFileServiceException('读取备份文件失败：系统未返回文件内容');
      }
      return content;
    }
    return File(path).readAsString();
  }

  @override
  Future<void> shareFile(String path) async {
    String sharePath = path;
    if (_isContentUri(path)) {
      final String? cachedPath;
      try {
        cachedPath = await androidSafChannel.invokeMethod<String>(
          'cacheExportUri',
          <String, String>{
            'uri': path,
            'suggestedName': backupFileBaseName(path),
          },
        );
      } on MissingPluginException {
        throw const BackupFileServiceException('分享备份文件失败：当前设备不支持系统文件读取');
      } on PlatformException catch (error) {
        throw BackupFileServiceException(
          '分享备份文件失败：${error.message ?? error.code}',
        );
      }
      if (cachedPath == null || cachedPath.isEmpty) {
        throw const BackupFileServiceException('分享备份文件失败：系统未返回本地缓存路径');
      }
      sharePath = cachedPath;
    }
    await SharePlus.instance.share(
      ShareParams(files: <XFile>[XFile(sharePath)]),
    );
  }
}
