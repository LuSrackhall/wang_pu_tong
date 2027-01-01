import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../backup/application/backup_controller.dart';
import '../../backup/data/backup_service.dart';

/// 升级前自动备份异常（fail-closed 阻断安装）。
class UpdateBackupException implements Exception {
  const UpdateBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一次升级前自动备份的结果。
class UpdateBackupResult {
  const UpdateBackupResult({required this.filePath});

  final String filePath;
}

/// 自动备份导出函数：写入 [savePath] 并返回导出结果。
typedef UpdateBackupExporter =
    Future<BackupExportResult> Function(String savePath);

/// 升级前本地账本自动备份（BR-021 / AC-019 / EX-021 / OQ-012 / OQ-024）。
///
/// 在 PackageInstaller commit 前调用 [ensureBackup]：写
/// `<应用文档目录>/backups/auto/wang_pu_tong_auto_<yyyyMMdd_HHmmss>.json`，
/// 成功后才允许继续安装；失败抛 [UpdateBackupException] 由调用方阻断安装。
class UpdateBackupGuard {
  UpdateBackupGuard({
    Future<Directory> Function()? directoryProvider,
    UpdateBackupExporter? exportBackup,
    DateTime Function()? clock,
    int keepCount = 3,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory,
       _exportBackup = exportBackup,
       _clock = clock ?? DateTime.now,
       _keepCount = keepCount;

  static const String autoBackupDirectoryName = 'backups/auto';
  static const String autoBackupFilePrefix = 'wang_pu_tong_auto_';

  final Future<Directory> Function() _directoryProvider;
  final UpdateBackupExporter? _exportBackup;
  final DateTime Function() _clock;
  final int _keepCount;

  Future<UpdateBackupResult> ensureBackup() async {
    final Directory documents = await _directoryProvider();
    final Directory autoDirectory = Directory(
      '${documents.path}/$autoBackupDirectoryName',
    );
    await autoDirectory.create(recursive: true);
    final String fileName =
        '$autoBackupFilePrefix${_formatTimestamp(_clock())}.json';
    final String savePath = '${autoDirectory.path}/$fileName';
    try {
      final UpdateBackupExporter? exporter = _exportBackup;
      if (exporter == null) {
        throw const UpdateBackupException('未配置备份导出函数');
      }
      final BackupExportResult result = await exporter(savePath);
      final String producedPath = result.filePath.isEmpty
          ? savePath
          : result.filePath;
      final File produced = File(producedPath);
      if (!await produced.exists()) {
        throw const UpdateBackupException('备份文件不存在');
      }
      if (await produced.length() <= 0) {
        throw const UpdateBackupException('备份文件为空');
      }
      await _pruneAutoBackups(autoDirectory);
      return UpdateBackupResult(filePath: producedPath);
    } on UpdateBackupException {
      rethrow;
    } on Object catch (error) {
      throw UpdateBackupException('$error');
    }
  }

  Future<void> _pruneAutoBackups(Directory autoDirectory) async {
    final List<File> autoFiles = <File>[];
    await for (final FileSystemEntity entity in autoDirectory.list(
      followLinks: false,
    )) {
      if (entity is File &&
          _baseName(entity.path).startsWith(autoBackupFilePrefix)) {
        autoFiles.add(entity);
      }
    }
    autoFiles.sort((File a, File b) {
      final DateTime aTime = a.statSync().modified;
      final DateTime bTime = b.statSync().modified;
      if (aTime != bTime) {
        return bTime.compareTo(aTime);
      }
      return b.path.compareTo(a.path);
    });
    for (int index = _keepCount; index < autoFiles.length; index += 1) {
      try {
        await autoFiles[index].delete();
      } on Object {
        // 清理失败不阻断本次备份。
      }
    }
  }

  static String _baseName(String path) {
    final int separator = path.lastIndexOf(Platform.pathSeparator);
    return separator < 0 ? path : path.substring(separator + 1);
  }

  static String _formatTimestamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}_'
        '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }
}

final updateBackupGuardProvider = Provider<UpdateBackupGuard>((Ref ref) {
  return UpdateBackupGuard(
    exportBackup: (String savePath) async {
      final BackupService service = await ref.read(
        backupServiceProvider.future,
      );
      return service.export(savePath: savePath);
    },
  );
});
