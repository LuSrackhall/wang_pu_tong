import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// 系统文件服务 Provider；报表导出等场景可复用同一分享能力。
final backupFileServiceProvider = Provider<BackupFileService>(
  (Ref ref) => const SystemBackupFileService(),
);

/// 系统文件对话框在超时时间内未完成时的提示错误。
final class SystemFilePickerTimeout implements Exception {
  const SystemFilePickerTimeout(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 备份文件读写与系统分享抽象，便于测试注入内存实现。
abstract class BackupFileService {
  /// 把导出内容保存为文件，返回最终文件路径。
  Future<String> saveExport(String suggestedName, String content);

  /// 把导出内容写入指定路径，返回该路径。
  Future<String> saveExportToPath(String path, String content);

  /// 选择要导入的备份文件，返回文件路径；取消时返回 null。
  Future<String?> pickImportFile();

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
  const SystemBackupFileService({
    this.filePickerTimeout = const Duration(seconds: 30),
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider;

  /// 回退保存目录名：应用文档目录下的备份子目录。
  static const String backupDirectoryName = 'wang_pu_tong_backups';

  /// 原生文件对话框无响应时停止等待的时长。
  final Duration filePickerTimeout;

  final Future<Directory> Function()? _directoryProvider;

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
      throw StateError('未选择保存位置');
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
              label: '账本备份 / 商品档案包',
              extensions: <String>['json', 'csv', 'wptbak'],
            ),
          ],
        ),
      );
    } on TimeoutException {
      throw const SystemFilePickerTimeout('系统文件选择对话框等待超时');
    }
    return file?.path;
  }

  @override
  Future<String> readFile(String path) => File(path).readAsString();

  @override
  Future<void> shareFile(String path) async {
    await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(path)]));
  }
}
