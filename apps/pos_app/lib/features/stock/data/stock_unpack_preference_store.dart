import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// 拆箱单上次选择的搭配偏好。
class StockUnpackPreference {
  const StockUnpackPreference({
    required this.sourceStockUnitId,
    required this.targetStockUnitId,
  });

  final String sourceStockUnitId;
  final String targetStockUnitId;

  Map<String, Object?> toJson() => <String, Object?>{
    'source_stock_unit_id': sourceStockUnitId,
    'target_stock_unit_id': targetStockUnitId,
  };

  static StockUnpackPreference? tryFromJson(Map<String, Object?> json) {
    final Object? s = json['source_stock_unit_id'];
    final Object? t = json['target_stock_unit_id'];
    if (s is String && s.isNotEmpty && t is String && t.isNotEmpty) {
      return StockUnpackPreference(sourceStockUnitId: s, targetStockUnitId: t);
    }
    return null;
  }
}

/// 拆箱搭配偏好本地存储接口，便于测试注入内存实现。
abstract class StockUnpackPreferenceStore {
  Future<StockUnpackPreference?> read();

  Future<void> write(StockUnpackPreference preference);

  Future<void> clear();
}

/// 以应用支持目录下的 JSON 文件持久化拆箱搭配偏好。
class FileStockUnpackPreferenceStore implements StockUnpackPreferenceStore {
  FileStockUnpackPreferenceStore({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  /// 相对应用支持目录的存储路径。
  static const String relativePath = 'stock/unpack_preference.json';

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final Directory dir = await _directoryProvider();
    final File file = File('${dir.path}/$relativePath');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<StockUnpackPreference?> read() async {
    try {
      final File file = await _file();
      if (!await file.exists()) {
        return null;
      }
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return StockUnpackPreference.tryFromJson(
          Map<String, Object?>.from(decoded),
        );
      }
    } on Object {
      return null;
    }
    return null;
  }

  @override
  Future<void> write(StockUnpackPreference preference) async {
    try {
      final File file = await _file();
      await file.writeAsString(jsonEncode(preference.toJson()), flush: true);
    } on Object {
      // 偏好写入失败不影响拆箱主流程。
    }
  }

  @override
  Future<void> clear() async {
    try {
      final File file = await _file();
      if (await file.exists()) {
        await file.delete();
      }
    } on Object {
      // 偏好清理失败不影响拆箱主流程。
    }
  }
}

/// 拆箱搭配偏好存储。
final stockUnpackPreferenceStoreProvider = Provider<StockUnpackPreferenceStore>(
  (Ref ref) => FileStockUnpackPreferenceStore(),
);
