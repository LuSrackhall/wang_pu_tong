import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
class SystemBackupFileService implements BackupFileService {
  const SystemBackupFileService();

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    final FileSaveLocation? location = await getSaveLocation(
      suggestedName: suggestedName,
    );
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
