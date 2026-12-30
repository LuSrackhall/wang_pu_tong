import 'dart:convert';

import 'package:ledger_sqlite/ledger_sqlite.dart';

import 'backup_file_service.dart';

/// 备份业务错误。
final class BackupException implements Exception {
  BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 导出结果。
class BackupExportResult {
  const BackupExportResult({
    required this.filePath,
    required this.eventCount,
    required this.contentHash,
    required this.from,
    required this.to,
    this.encrypted = false,
    this.productCount = 0,
    this.orderCount = 0,
    this.shiftCount = 0,
  });

  final String filePath;
  final int eventCount;
  final String contentHash;
  final DateTime? from;
  final DateTime? to;

  /// 是否以口令加密格式导出。
  final bool encrypted;

  /// 导出事件投影中的商品记录数（含停用商品）。
  final int productCount;

  /// 导出事件投影中的订单（收银单）记录数（含已作废订单）。
  final int orderCount;

  /// 导出事件投影中的班次记录数。
  final int shiftCount;
}

/// 应用层备份与换机恢复服务。
///
/// 导出复用 [LedgerExporter] 的完整性与幂等语义；导入复用 [LedgerImporter]
/// 的校验、冲突报告与店铺身份恢复，保证「导入→继续追加→再次导出」闭环。
class BackupService {
  BackupService({
    required SqliteEventStore eventStore,
    required BackupFileService fileService,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _fileService = fileService,
       _clock = clock ?? DateTime.now;

  /// 本地账本占位店铺 ID；视为「尚未配置」，导入时允许被 manifest 采纳。
  static const String placeholderStoreId = 'local-store';

  /// 按时间范围导出的包被导入端硬性拒绝时的提示。
  ///
  /// 范围包只包含部分事件，仅用于审计与人工核对，不能作为恢复包导入。
  static const String rangeExportRejectionMessage =
      '审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入';

  final SqliteEventStore _eventStore;
  final BackupFileService _fileService;
  final DateTime Function() _clock;

  /// 导出（全量或时间范围）并写入文件，返回结果供界面展示与分享。
  ///
  /// [fileNamePrefix] 允许店主机换机备份等场景使用不同文件名前缀。
  /// [passphrase] 非空时备份内容以 AES-256-GCM 口令加密信封写入文件，
  /// 导入时必须提供同一口令；为空时保持旧版明文导出格式。
  /// [savePath] 非空时直接写入该路径，不打开系统保存对话框。
  Future<BackupExportResult> export({
    DateTime? from,
    DateTime? to,
    String fileNamePrefix = 'wang_pu_tong_backup',
    String? passphrase,
    String? savePath,
  }) async {
    final String storeId = _effectiveStoreId();
    final String? deviceId = _eventStore.meta('device_id');
    final List<LedgerEvent> events = _readAllEvents();
    final bundle = LedgerExporter(
      storeId: storeId,
      deviceId: deviceId,
    ).export(events, from: from, to: to, exportedAt: _clock());
    final DateTime now = _clock();
    final String stamp =
        '${now.year}${_two(now.month)}${_two(now.day)}-'
        '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
    final bool encrypted = passphrase != null && passphrase.isNotEmpty;
    final String suggestedName = from == null && to == null
        ? '${fileNamePrefix}_$stamp${encrypted ? '.wptbak' : '.json'}'
        : '${fileNamePrefix}_${stamp}_range${encrypted ? '.wptbak' : '.json'}';
    final String content = encrypted
        ? await EncryptedBackupEnvelope.encrypt(
            bundle.encode(),
            passphrase: passphrase,
          )
        : bundle.encode();
    final bool fullExport = from == null && to == null;
    final LedgerProjection? projection = fullExport
        ? LedgerProjection.rebuild(bundle.decodeEvents())
        : null;
    final String path = savePath != null
        ? await _fileService.saveExportToPath(savePath, content)
        : await _fileService.saveExport(suggestedName, content);
    return BackupExportResult(
      filePath: path,
      eventCount: bundle.events.length,
      contentHash: bundle.manifest.contentHash,
      from: from,
      to: to,
      encrypted: encrypted,
      productCount: projection?.stockUnits.stockUnits.length ?? 0,
      orderCount: projection?.sales.sales.length ?? 0,
      shiftCount: projection?.shifts.shifts.length ?? 0,
    );
  }

  /// 选择备份文件并导入，返回导入报告。
  ///
  /// [filePath] 非空时直接读取该路径，不打开系统文件选择对话框。
  Future<ImportReport> importFromFile({
    String? passphrase,
    String? filePath,
  }) async {
    final String? path = filePath ?? await _fileService.pickImportFile();
    if (path == null) {
      throw BackupException('未选择备份文件');
    }
    final String content = await _fileService.readFile(path);
    return importContent(content, passphrase: passphrase);
  }

  /// 从指定路径的备份文件导入，返回导入报告。
  Future<ImportReport> importFromPath(String path, {String? passphrase}) async {
    final String content = await _fileService.readFile(path);
    return importContent(content, passphrase: passphrase);
  }

  /// 列出最近可导入的备份文件（按修改时间倒序，最多 5 条）。
  Future<List<RecentBackupFile>> listRecentBackups() =>
      _fileService.listRecentBackups();

  /// 解析备份文件文本并导入，返回导入报告。
  ///
  /// [content] 为加密信封时用 [passphrase] 解密后导入；明文旧格式仍可直接导入。
  Future<ImportReport> importContent(
    String content, {
    String? passphrase,
  }) async {
    final String plainContent;
    try {
      plainContent = await decryptBackupContentIfNeeded(
        content,
        passphrase: passphrase,
      );
    } on EncryptedBackupException catch (error) {
      throw BackupException(error.message);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(plainContent);
    } on FormatException catch (error) {
      throw BackupException('备份文件不是有效 JSON：${error.message}');
    }
    if (decoded is! Map) {
      throw BackupException('备份文件格式不正确');
    }
    final LedgerExportBundle bundle;
    try {
      bundle = LedgerExportBundle.fromJson(Map<String, Object?>.from(decoded));
    } on LedgerExportException catch (error) {
      throw BackupException('备份文件校验失败：${error.message}');
    }
    return importBundle(bundle);
  }

  /// 导入已解析并校验过完整性的备份包。
  ///
  /// 按时间范围导出的包在导入端硬性拒绝：这类包只用于审计与人工核对，
  /// 缺失历史事件，不能作为恢复包写入账本。
  Future<ImportReport> importBundle(LedgerExportBundle bundle) async {
    if (bundle.manifest.rangeFrom != null || bundle.manifest.rangeTo != null) {
      throw BackupException(rangeExportRejectionMessage);
    }
    final String? rawLocalStoreId = _eventStore.meta('store_id');
    final String localStoreId = rawLocalStoreId ?? '';
    final bool ledgerEmpty = _eventStore.count() == 0;
    // 空账本上的店铺身份（含首次启动自动生成）可被备份 manifest 采纳：
    // 换机恢复的目标就是一台尚未写入业务数据的新设备。
    final bool hasRealStoreId =
        !ledgerEmpty &&
        localStoreId.isNotEmpty &&
        localStoreId != placeholderStoreId;
    final String manifestStoreId = bundle.manifest.storeId;
    if (!hasRealStoreId && !ledgerEmpty && manifestStoreId != localStoreId) {
      throw BackupException(
        '当前设备已有 ${_eventStore.count()} 条店铺数据记录，'
        '无法直接恢复为店铺 $manifestStoreId 的备份；'
        '请先在空设备上恢复，或导出并清空本地数据后再导入',
      );
    }
    final bool needsAdoption = ledgerEmpty && localStoreId != manifestStoreId;
    if (needsAdoption) {
      // 让导入器把 manifest.storeId 采纳为本地店铺身份。
      _eventStore.setMeta('store_id', '');
    }
    final importer = LedgerImporter(
      target: _eventStore,
      batchRecorder: _eventStore,
      expectedStoreId: hasRealStoreId ? localStoreId : null,
    );
    var imported = false;
    try {
      final report = importer.import(bundle, importedAt: _clock());
      imported = true;
      return report;
    } finally {
      if (needsAdoption && !imported) {
        _eventStore.setMeta('store_id', rawLocalStoreId ?? '');
      }
    }
  }

  /// 分享已导出的备份文件。
  Future<void> share(String path) => _fileService.shareFile(path);

  String _effectiveStoreId() {
    final String? storeId = _eventStore.meta('store_id');
    if (storeId == null || storeId.isEmpty) {
      return placeholderStoreId;
    }
    return storeId;
  }

  List<LedgerEvent> _readAllEvents() {
    final events = <LedgerEvent>[];
    Hlc? cursor;
    const pageSize = 1000;
    while (true) {
      final page = _eventStore.eventsByHlc(after: cursor, limit: pageSize);
      events.addAll(page);
      if (page.length < pageSize) {
        break;
      }
      cursor = page.last.hlc;
    }
    return events;
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
