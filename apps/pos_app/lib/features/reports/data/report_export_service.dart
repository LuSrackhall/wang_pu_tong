import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/report_exporter.dart';
import '../domain/report_models.dart';

/// 一次导出的结果：格式与生成的文件绝对路径。
class ReportExportResult {
  const ReportExportResult({required this.format, required this.files});

  final String format;
  final List<String> files;
}

/// 把报表写入应用文档目录，供人工核对或转发。
class ReportExportService {
  ReportExportService({
    Future<Directory> Function()? directoryProvider,
    ReportExporter? exporter,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory,
       _exporter = exporter ?? const ReportExporter();

  final Future<Directory> Function() _directoryProvider;
  final ReportExporter _exporter;

  /// 导出完整 JSON 报表，返回生成的文件路径。
  Future<ReportExportResult> exportJson(ReportBundle bundle) async {
    final Directory directory = await _createExportDirectory(bundle);
    final File file = File('${directory.path}/report.json');
    await file.writeAsString(_exporter.encodeJson(bundle));
    return ReportExportResult(format: 'json', files: <String>[file.path]);
  }

  /// 导出全部 CSV 报表，返回生成的文件路径列表。
  Future<ReportExportResult> exportCsv(ReportBundle bundle) async {
    final Directory directory = await _createExportDirectory(bundle);
    final List<String> paths = <String>[];
    final Map<String, String> files = _exporter.exportCsvFiles(bundle);
    for (final MapEntry<String, String> entry in files.entries) {
      final File file = File('${directory.path}/${entry.key}');
      await file.writeAsString(entry.value);
      paths.add(file.path);
    }
    return ReportExportResult(
      format: 'csv',
      files: List<String>.unmodifiable(paths),
    );
  }

  Future<Directory> _createExportDirectory(ReportBundle bundle) async {
    final Directory base = await _directoryProvider();
    final String stamp = bundle.generatedAt
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp('[^0-9A-Za-z]'), '-');
    final Directory directory = Directory(
      '${base.path}/wang_pu_tong_reports/$stamp',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }
}
