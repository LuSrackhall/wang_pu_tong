import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 店铺配置本地存储接口，便于测试注入内存实现。
abstract class StoreConfigLocalStore {
  Future<String?> read();

  Future<void> write(String content);
}

/// 以应用支持目录下的 JSON 文件持久化店铺拓扑与角色配置。
class FileStoreConfigLocalStore implements StoreConfigLocalStore {
  FileStoreConfigLocalStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  /// 相对应用支持目录的存储路径。
  static const String relativePath = 'store/store_config.json';

  final Future<Directory> Function() _directoryProvider;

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
