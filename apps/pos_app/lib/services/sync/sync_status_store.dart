import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 同步状态本地存储接口，便于测试注入内存实现。
abstract class SyncStatusStore {
  Future<String?> read();

  Future<void> write(String content);
}

/// 以应用支持目录下的 JSON 文件持久化各对端的同步状态。
class FileSyncStatusStore implements SyncStatusStore {
  FileSyncStatusStore({
    Future<Directory> Function()? directoryProvider,
    this.relativePath = defaultRelativePath,
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  /// 默认相对应用支持目录的存储路径。
  static const String defaultRelativePath = 'sync/sync_status.json';

  final Future<Directory> Function() _directoryProvider;

  /// 相对应用支持目录的存储路径。
  final String relativePath;

  Future<File> _file() async {
    final Directory directory = await _directoryProvider();
    final File file = File('${directory.path}/$relativePath');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<String?> read() async {
    final File file = await _file();
    if (!await file.exists()) {
      return null;
    }
    return file.readAsString();
  }

  @override
  Future<void> write(String content) async {
    final File file = await _file();
    await file.writeAsString(content, flush: true);
  }
}
