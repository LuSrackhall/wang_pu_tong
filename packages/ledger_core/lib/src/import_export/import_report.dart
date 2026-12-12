/// 导入时单条事件被拒绝的原因。
enum ImportRejectionReason {
  /// 事件 `store_id` 与导出 manifest 的店铺不一致。
  foreignStore('foreign_store'),

  /// 事件的 `schema_version` 超出当前构建支持的范围。
  unsupportedSchemaVersion('unsupported_schema_version'),

  /// 事件 JSON 结构损坏，无法解析为领域事件。
  malformedEvent('malformed_event');

  const ImportRejectionReason(this.wireName);

  /// 写入报告 JSON 时使用的稳定标识。
  final String wireName;
}

/// `(device_id, seq)` 上出现两个不同 `event_id` 时记录的唯一性冲突。
///
/// 账本以 `event_id` 幂等，但同一设备序号只能属于一个事件；出现冲突时
/// 导入方不会覆盖已有事件，而是把冲突留给人工处理。
final class ImportConflict {
  const ImportConflict({
    required this.deviceId,
    required this.seq,
    required this.existingEventId,
    required this.incomingEventId,
    required this.existingSource,
  });

  final String deviceId;
  final int seq;

  /// 已占用该 `(device_id, seq)` 的 event_id。
  final String existingEventId;

  /// 导入包内试图占用同一序号的事件 ID。
  final String incomingEventId;

  /// 冲突来源：`target` 表示目标账本已有事件，`batch` 表示同一批内已有事件。
  final String existingSource;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'seq': seq,
    'existing_event_id': existingEventId,
    'incoming_event_id': incomingEventId,
    'existing_source': existingSource,
  };
}

/// 一条被拒绝的事件及原因。
final class ImportRejection {
  const ImportRejection({
    required this.eventId,
    required this.reason,
    required this.message,
  });

  /// 事件 ID；原始 JSON 缺少或损坏 event_id 时为 null。
  final String? eventId;
  final ImportRejectionReason reason;
  final String message;

  Map<String, Object?> toJson() => <String, Object?>{
    'event_id': eventId,
    'reason': reason.wireName,
    'message': message,
  };
}

/// 一次导入的批次报告。
///
/// 报告覆盖导出包内全部事件：`importedEvents + duplicateEvents +
/// conflictEvents + rejectedEvents == totalEvents`。当 [complete] 为 true
/// 时，导出包内每个事件要么本次写入、要么已存在于目标账本，可用于换机恢复
/// 的完整性确认。
final class ImportReport {
  const ImportReport({
    required this.batchId,
    required this.storeId,
    required this.sourceDeviceId,
    required this.exportedAt,
    required this.importedAt,
    required this.totalEvents,
    required this.importedEvents,
    required this.duplicateEvents,
    required this.conflictEvents,
    required this.rejectedEvents,
    this.rangeFrom,
    this.rangeTo,
    required this.contentHash,
    required this.batchRecorded,
    required this.conflicts,
    required this.rejections,
  });

  /// 批次 ID，由导出内容哈希派生；同一文件重复导入使用同一批次 ID。
  final String batchId;

  final String storeId;
  final String? sourceDeviceId;
  final DateTime exportedAt;
  final DateTime importedAt;

  final int totalEvents;
  final int importedEvents;
  final int duplicateEvents;
  final int conflictEvents;
  final int rejectedEvents;

  /// 按时间范围导出时的起始时间；全量导出为 null。
  final DateTime? rangeFrom;

  /// 按时间范围导出时的结束时间；全量导出为 null。
  final DateTime? rangeTo;

  /// 是否为按时间范围导出的审计包。
  bool get isRangeExport => rangeFrom != null || rangeTo != null;

  /// 是否为全量导出包。
  bool get isFullBackup => !isRangeExport;

  /// 导出包的内容哈希。
  final String contentHash;

  /// 是否已把本报告写入目标的导入批次记录。
  final bool batchRecorded;

  final List<ImportConflict> conflicts;
  final List<ImportRejection> rejections;

  /// 导出包内所有事件是否都已存在于目标账本（无冲突、无拒绝）。
  bool get complete => conflictEvents == 0 && rejectedEvents == 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'batch_id': batchId,
    'store_id': storeId,
    'source_device_id': sourceDeviceId,
    'exported_at': exportedAt.toUtc().toIso8601String(),
    'imported_at': importedAt.toUtc().toIso8601String(),
    'total_events': totalEvents,
    'imported_events': importedEvents,
    'duplicate_events': duplicateEvents,
    'conflict_events': conflictEvents,
    'rejected_events': rejectedEvents,
    'range_from': rangeFrom?.toUtc().toIso8601String(),
    'range_to': rangeTo?.toUtc().toIso8601String(),
    'is_full_backup': isFullBackup,
    'complete': complete,
    'content_hash': contentHash,
    'batch_recorded': batchRecorded,
    'conflicts': conflicts.map((conflict) => conflict.toJson()).toList(),
    'rejections': rejections.map((rejection) => rejection.toJson()).toList(),
  };
}
