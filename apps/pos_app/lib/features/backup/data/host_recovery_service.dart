import 'dart:convert';

import 'package:ledger_sqlite/ledger_sqlite.dart';

import 'backup_file_service.dart';
import 'backup_service.dart';

/// 店主机换机恢复的账本校验结果。
final class HostRecoveryVerification {
  const HostRecoveryVerification({
    required this.backupEvents,
    required this.ledgerEvents,
    required this.matchedEvents,
    required this.storeIdVerified,
    required this.vectorVerified,
  });

  /// 备份包中的事件数。
  final int backupEvents;

  /// 恢复后本地账本的事件总数。
  final int ledgerEvents;

  /// 备份事件在本地账本中找到且内容一致的数量。
  final int matchedEvents;

  /// 恢复后本地 store_id 是否与备份 manifest 一致。
  final bool storeIdVerified;

  /// 恢复后本地各设备最大 seq 是否覆盖备份 manifest 的版本向量。
  final bool vectorVerified;

  /// 备份中的每个事件是否都能在恢复后的账本中逐条对上。
  ///
  /// `received_at` 是接收方本地观测时间，导入时按设计重写，因此不参与
  /// 逐事件内容比对（与 [computeLedgerEventContentHash] 的语义一致）。
  bool get complete =>
      matchedEvents == backupEvents && storeIdVerified && vectorVerified;
}

/// 店主机换机恢复报告。
final class HostRecoveryReport {
  const HostRecoveryReport({
    required this.storeId,
    required this.sourceDeviceId,
    required this.exportedAt,
    required this.recoveredAt,
    required this.contentHash,
    this.rangeFrom,
    this.rangeTo,
    required this.importReport,
    required this.verification,
    required this.becameStoreHost,
  });

  /// 备份所属店铺 ID。
  final String storeId;

  /// 生成备份的原店主机设备 ID；手工构造的备份可能为空。
  final String? sourceDeviceId;

  /// 备份导出时间。
  final DateTime exportedAt;

  /// 本次恢复完成时间。
  final DateTime recoveredAt;

  /// 备份 manifest 的内容哈希。
  final String contentHash;

  /// 备份按时间范围导出时的起始时间；全量备份为 null。
  final DateTime? rangeFrom;

  /// 备份按时间范围导出时的结束时间；全量备份为 null。
  final DateTime? rangeTo;

  /// 是否为全量备份（而非按时间范围导出的审计包）。
  bool get isFullBackup => rangeFrom == null && rangeTo == null;

  /// 事件导入报告（数量、重复、冲突与拒绝明细）。
  final ImportReport importReport;

  /// 恢复后账本校验结果。
  final HostRecoveryVerification verification;

  /// 恢复后本机是否已切换为店主机并开始广播。
  final bool becameStoreHost;

  /// 备份事件数。
  int get backupEvents => verification.backupEvents;

  /// 恢复后账本事件总数。
  int get ledgerEvents => verification.ledgerEvents;

  /// 本次实际写入的事件数。
  int get importedEvents => importReport.importedEvents;

  /// 校验通过的事件数。
  int get matchedEvents => verification.matchedEvents;

  /// 备份内容与恢复后账本一致。
  bool get verified => verification.complete;

  /// 恢复完整成功：账本一致且没有冲突或拒绝事件。
  bool get complete =>
      verified &&
      importReport.conflictEvents == 0 &&
      importReport.rejectedEvents == 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'store_id': storeId,
    'source_device_id': sourceDeviceId,
    'exported_at': exportedAt.toUtc().toIso8601String(),
    'recovered_at': recoveredAt.toUtc().toIso8601String(),
    'content_hash': contentHash,
    'range_from': rangeFrom?.toUtc().toIso8601String(),
    'range_to': rangeTo?.toUtc().toIso8601String(),
    'is_full_backup': isFullBackup,
    'backup_events': backupEvents,
    'ledger_events': ledgerEvents,
    'matched_events': matchedEvents,
    'imported_events': importedEvents,
    'duplicate_events': importReport.duplicateEvents,
    'conflict_events': importReport.conflictEvents,
    'rejected_events': importReport.rejectedEvents,
    'store_id_verified': verification.storeIdVerified,
    'vector_verified': verification.vectorVerified,
    'verified': verified,
    'complete': complete,
    'became_store_host': becameStoreHost,
  };
}

/// 换机恢复失败；[report] 在导入已发生但校验未通过时携带现场报告。
final class HostRecoveryException implements Exception {
  const HostRecoveryException(this.message, {this.report});

  final String message;
  final HostRecoveryReport? report;

  @override
  String toString() => message;
}

/// 把本机切换为店主机（由调用方注入，通常更新店铺配置并启动广播）。
typedef StoreHostPromoter = Future<void> Function();

/// 店主机全量备份与换机恢复服务。
///
/// 导出复用 [BackupService.export] 的全量事件与 manifest 哈希，且只允许
/// 店主机角色执行；恢复在 [BackupService.importBundle] 的幂等导入之前，
/// 先拒绝按时间范围导出的审计包，并只允许空账本（或显式开启的恢复模式），
/// 之后逐事件比对内容、店铺身份与版本向量，确认「备份/恢复后账本一致」，
/// 最后把本机切换为店主机，供店内终端重新发现并连接。
final class HostRecoveryService {
  HostRecoveryService({
    required SqliteEventStore eventStore,
    required BackupFileService fileService,
    Future<StoreConfig> Function()? storeConfigLoader,
    StoreHostPromoter? promoteToStoreHost,
    bool allowNonEmptyRestore = false,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _fileService = fileService,
       _storeConfigLoader = storeConfigLoader,
       _promoteToStoreHost = promoteToStoreHost,
       _allowNonEmptyRestore = allowNonEmptyRestore,
       _clock = clock ?? DateTime.now;

  /// 换机备份的文件名前缀。
  static const String exportFileNamePrefix = 'wang_pu_tong_host_backup';

  /// 最近一次恢复报告在账本元数据中的键。
  static const String lastReportMetaKey = 'host_recovery.last_report';

  final SqliteEventStore _eventStore;
  final BackupFileService _fileService;
  final Future<StoreConfig> Function()? _storeConfigLoader;
  final StoreHostPromoter? _promoteToStoreHost;
  final bool _allowNonEmptyRestore;
  final DateTime Function() _clock;

  /// 当前账本是否为空（只读），供换机恢复资格判断。
  bool get ledgerIsEmpty => _eventStore.count() == 0;

  BackupService get _backupService => BackupService(
    eventStore: _eventStore,
    fileService: _fileService,
    clock: _clock,
  );

  /// 导出店主机全量备份文件。
  ///
  /// 只有店主机（[StoreConfig.isStoreHost]）可以导出；其他角色导出的账本
  /// 可能不完整，不能作为换机恢复源。传入 [passphrase] 时加密导出。
  Future<BackupExportResult> exportHostBackup({String? passphrase}) async {
    final StoreConfig? config = await _storeConfigLoader?.call();
    if (config?.isStoreHost != true) {
      throw const HostRecoveryException('只有主收银机可以导出换机备份');
    }
    return _backupService.export(
      fileNamePrefix: exportFileNamePrefix,
      passphrase: passphrase,
    );
  }

  /// 分享已导出的备份文件。
  Future<void> share(String path) => _fileService.shareFile(path);

  /// 选择备份文件执行换机恢复，成功后本机成为新的店主机。
  Future<HostRecoveryReport> restoreFromFile({String? passphrase}) async {
    final String? path = await _fileService.pickImportFile();
    if (path == null) {
      throw const HostRecoveryException('未选择备份文件');
    }
    final String content = await _fileService.readFile(path);
    return restoreFromContent(content, passphrase: passphrase);
  }

  /// 从备份文件文本执行换机恢复。
  Future<HostRecoveryReport> restoreFromContent(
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
      throw HostRecoveryException(error.message);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(plainContent);
    } on FormatException catch (error) {
      throw HostRecoveryException('备份文件不是有效 JSON：${error.message}');
    }
    if (decoded is! Map) {
      throw const HostRecoveryException('备份文件格式不正确');
    }
    final LedgerExportBundle bundle;
    try {
      bundle = LedgerExportBundle.fromJson(Map<String, Object?>.from(decoded));
    } on LedgerExportException catch (error) {
      throw HostRecoveryException('备份文件校验失败：${error.message}');
    }
    _rejectRangeExport(bundle);
    return restoreBundle(bundle);
  }

  /// 导入已解析并校验过完整性的备份包，并完成恢复校验与角色接管。
  Future<HostRecoveryReport> restoreBundle(LedgerExportBundle bundle) async {
    _rejectRangeExport(bundle);
    if (!_allowNonEmptyRestore && _eventStore.count() != 0) {
      throw const HostRecoveryException('换机恢复只能在店铺数据为空的新设备上执行');
    }
    final ImportReport importReport;
    try {
      importReport = await _backupService.importBundle(bundle);
    } on BackupException catch (error) {
      throw HostRecoveryException(error.message);
    } on ImportStoreMismatchException catch (error) {
      throw HostRecoveryException('备份店铺与当前店铺不一致：$error');
    }

    final HostRecoveryVerification verification = _verify(bundle);
    HostRecoveryReport report = HostRecoveryReport(
      storeId: bundle.manifest.storeId,
      sourceDeviceId: bundle.manifest.deviceId,
      exportedAt: bundle.manifest.exportedAt,
      recoveredAt: _clock().toUtc(),
      contentHash: bundle.manifest.contentHash,
      rangeFrom: bundle.manifest.rangeFrom,
      rangeTo: bundle.manifest.rangeTo,
      importReport: importReport,
      verification: verification,
      becameStoreHost: false,
    );
    _record(report);

    if (!report.complete) {
      throw HostRecoveryException(_failureMessage(report), report: report);
    }

    final StoreHostPromoter? promoter = _promoteToStoreHost;
    if (promoter != null) {
      await promoter();
      report = HostRecoveryReport(
        storeId: report.storeId,
        sourceDeviceId: report.sourceDeviceId,
        exportedAt: report.exportedAt,
        recoveredAt: report.recoveredAt,
        contentHash: report.contentHash,
        rangeFrom: report.rangeFrom,
        rangeTo: report.rangeTo,
        importReport: report.importReport,
        verification: report.verification,
        becameStoreHost: true,
      );
      _record(report);
    }
    return report;
  }

  /// 拒绝按时间范围导出的审计包。
  ///
  /// 范围包只包含部分事件，恢复后会缺少历史数据，不能作为换机恢复源。
  void _rejectRangeExport(LedgerExportBundle bundle) {
    if (bundle.manifest.rangeFrom != null || bundle.manifest.rangeTo != null) {
      throw const HostRecoveryException('审计导出（不可恢复）的包仅用于审计，不能作为换机恢复包');
    }
  }

  HostRecoveryVerification _verify(LedgerExportBundle bundle) {
    final List<LedgerEvent> ledgerEvents = _readAllEvents();
    final Map<String, LedgerEvent> byId = <String, LedgerEvent>{
      for (final LedgerEvent event in ledgerEvents) event.eventId: event,
    };
    var matched = 0;
    for (final Map<String, Object?> raw in bundle.events) {
      final Object? rawEventId = raw['event_id'];
      if (rawEventId is! String) {
        continue;
      }
      final LedgerEvent? stored = byId[rawEventId];
      if (stored == null) {
        continue;
      }
      final String incomingHash = computeLedgerEventContentHash(raw);
      final String storedHash = computeLedgerEventContentHash(stored.toJson());
      if (incomingHash == storedHash) {
        matched++;
      }
    }
    final String? storeId = _eventStore.meta('store_id');
    final Map<String, int> maxSeqByDevice = <String, int>{};
    for (final LedgerEvent event in ledgerEvents) {
      final int current = maxSeqByDevice[event.deviceId] ?? 0;
      if (event.seq > current) {
        maxSeqByDevice[event.deviceId] = event.seq;
      }
    }
    var vectorVerified = true;
    for (final MapEntry<String, int> entry in bundle.manifest.vector.entries) {
      if ((maxSeqByDevice[entry.key] ?? 0) < entry.value) {
        vectorVerified = false;
        break;
      }
    }
    return HostRecoveryVerification(
      backupEvents: bundle.events.length,
      ledgerEvents: ledgerEvents.length,
      matchedEvents: matched,
      storeIdVerified: storeId == bundle.manifest.storeId,
      vectorVerified: vectorVerified,
    );
  }

  String _failureMessage(HostRecoveryReport report) {
    final List<String> problems = <String>[
      if (!report.verification.storeIdVerified) '店铺 ID 不一致',
      if (!report.verification.vectorVerified) '版本向量不完整',
      if (report.matchedEvents != report.backupEvents)
        '内容不一致 ${report.matchedEvents}/${report.backupEvents}',
      if (report.importReport.conflictEvents > 0)
        '冲突 ${report.importReport.conflictEvents} 条',
      if (report.importReport.rejectedEvents > 0)
        '拒绝 ${report.importReport.rejectedEvents} 条',
    ];
    return '恢复校验未通过：${problems.join('；')}';
  }

  void _record(HostRecoveryReport report) {
    _eventStore.setMeta(lastReportMetaKey, jsonEncode(report.toJson()));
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
}
