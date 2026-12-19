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

/// 备份文件读写与系统分享抽象，便于测试注入内存实现。
abstract class BackupFileService {
  /// 把导出内容保存为文件，返回最终文件路径。
  Future<String> saveExport(String suggestedName, String content);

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
class SystemBackupFileService implements BackupFileService {
  const SystemBackupFileService({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider;

  /// 回退保存目录名：应用文档目录下的备份子目录。
  static const String backupDirectoryName = 'wang_pu_tong_backups';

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

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    final FileSaveLocation? location;
    try {
      location = await getSaveLocation(suggestedName: suggestedName);
    } on UnimplementedError {
      return _saveExportToAppDirectory(suggestedName, content);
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
    final XFile? file = await openFile(
      acceptedTypeGroups: <XTypeGroup>[
        const XTypeGroup(
          label: '账本备份 / 商品档案包',
          extensions: <String>['json', 'csv', 'wptbak'],
        ),
      ],
    );
    return file?.path;
  }

  @override
  Future<String> readFile(String path) => File(path).readAsString();

  @override
  Future<void> shareFile(String path) async {
    await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(path)]));
  }
}
