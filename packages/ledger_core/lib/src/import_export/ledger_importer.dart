import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../event.dart';
import '../projections/projection_support.dart';
import 'import_report.dart';
import 'ledger_export_bundle.dart';

/// 导入目标：能够检测重复/冲突并批量写入已校验事件的账本存储。
///
/// `ledger_core` 不直接依赖具体存储；SQLite 存储与内存模拟账本通过实现
/// 本接口参与导入流程，便于测试与换机恢复演练。
abstract interface class ImportTarget {
  /// 返回 [eventIds] 中已存在于目标账本的事件 ID。
  Set<String> existingEventIds(Iterable<String> eventIds);

  /// 返回占用 `(deviceId, seq)` 的 event_id；该序号未被占用时返回 null。
  String? eventIdForSequence(String deviceId, int seq);

  /// 批量写入导入事件，返回实际插入的行数；重复事件必须幂等忽略。
  int appendImportedBatch(Iterable<LedgerEvent> events);
}

/// 可恢复店铺身份的导入目标。
///
/// 换机恢复时目标账本通常为空；导入器会把 manifest 的 `store_id` 采纳为
/// 本地店铺身份，保证恢复后继续追加的本地事件与原店铺一致。
abstract interface class StoreIdentityTarget {
  /// 本地店铺 ID；尚未配置时返回 null 或空字符串。
  String? get storeId;

  /// 在本地店铺 ID 为空时采纳导入包的店铺 ID。
  void adoptStoreId(String storeId);
}

/// 可返回已有事件内容哈希的导入目标，用于识别同 ID 不同内容的冲突。
abstract interface class EventContentHashTarget {
  /// 事件 ID -> 事件内容哈希（与 [computeLedgerEventContentHash] 一致）。
  Map<String, String> eventContentHashes(Iterable<String> eventIds);
}

/// 计算单条事件 JSON 的稳定内容哈希。
///
/// `received_at` 是接收方本地观测时间（导入/同步时会被重写），不参与
/// 内容比较；其余字段（含 payload）全部纳入。
String computeLedgerEventContentHash(Map<String, Object?> eventJson) {
  final normalized = Map<String, Object?>.from(eventJson)
    ..remove('received_at');
  return sha256
      .convert(utf8.encode(jsonEncode(canonicalProjectionJson(normalized))))
      .toString();
}

/// 可持久化导入批次报告的目标。
abstract interface class ImportBatchRecorder {
  /// 记录一次导入批次；同一 `batchId` 重复记录应幂等忽略并返回 false。
  bool recordImportBatch({
    required String batchId,
    required String source,
    required int eventCount,
    required int duplicateCount,
    String? contentHash,
    DateTime? importedAt,
  });
}

/// 导入文件的店铺与本地店铺不一致。
final class ImportStoreMismatchException implements Exception {
  const ImportStoreMismatchException({
    required this.localStoreId,
    required this.remoteStoreId,
  });

  final String localStoreId;
  final String remoteStoreId;

  @override
  String toString() =>
      'ImportStoreMismatchException: local store $localStoreId, '
      'import store $remoteStoreId';
}

/// 把账本导出包幂等导入到 [ImportTarget]。
///
/// 导入前强制校验导出包完整性；逐条事件检查店铺、schema 版本与
/// `(device_id, seq)` 冲突，任何异常都不会阻断其余事件写入，而是完整记录
/// 在返回的 [ImportReport] 中供人工核对。
final class LedgerImporter {
  LedgerImporter({
    required this.target,
    this.batchRecorder,
    this.expectedStoreId,
    this.decodeEvent = LedgerEvent.fromJson,
  });

  final ImportTarget target;

  /// 可选的导入批次记录器；提供时会在导入结束后写入批次报告。
  final ImportBatchRecorder? batchRecorder;

  /// 本地店铺 ID；非空时与导出 manifest 的店铺不一致会直接拒绝整包。
  final String? expectedStoreId;

  /// 事件解码器；默认 [LedgerEvent.fromJson]，测试可注入旧端解码器。
  final LedgerEvent Function(Map<String, Object?>) decodeEvent;

  /// 导入 [bundle] 并返回批次报告。
  ///
  /// [importedAt] 仅用于确定性测试，生产调用应省略。
  ImportReport import(LedgerExportBundle bundle, {DateTime? importedAt}) {
    bundle.verifyIntegrity();
    final manifest = bundle.manifest;
    final localStoreId = expectedStoreId;
    if (localStoreId != null && localStoreId != manifest.storeId) {
      throw ImportStoreMismatchException(
        localStoreId: localStoreId,
        remoteStoreId: manifest.storeId,
      );
    }
    final identityTarget = target is StoreIdentityTarget
        ? target as StoreIdentityTarget
        : null;
    if (identityTarget != null) {
      final String? currentStoreId = identityTarget.storeId;
      if (currentStoreId == null || currentStoreId.isEmpty) {
        identityTarget.adoptStoreId(manifest.storeId);
      } else if (currentStoreId != manifest.storeId &&
          expectedStoreId == null) {
        throw ImportStoreMismatchException(
          localStoreId: currentStoreId,
          remoteStoreId: manifest.storeId,
        );
      }
    }

    final existingIds = target.existingEventIds(_rawEventIds(bundle.events));
    final existingHashes = target is EventContentHashTarget
        ? (target as EventContentHashTarget).eventContentHashes(existingIds)
        : const <String, String>{};
    final acceptedHashes = <String, String>{};

    final accepted = <LedgerEvent>[];
    final acceptedIds = <String>{};
    final seqOwners = <String, String>{};
    final conflicts = <ImportConflict>[];
    final rejections = <ImportRejection>[];

    for (final raw in bundle.events) {
      final rawEventId = raw['event_id'];
      final eventId = rawEventId is String && rawEventId.isNotEmpty
          ? rawEventId
          : null;

      if (raw['store_id'] != manifest.storeId) {
        rejections.add(
          ImportRejection(
            eventId: eventId,
            reason: ImportRejectionReason.foreignStore,
            message:
                'event belongs to store ${raw['store_id']}, '
                'expected ${manifest.storeId}',
          ),
        );
        continue;
      }

      final schemaVersion = raw['schema_version'];
      if (schemaVersion is! int ||
          !EventSchemaRegistry.isSupportedSchemaVersion(schemaVersion)) {
        rejections.add(
          ImportRejection(
            eventId: eventId,
            reason: ImportRejectionReason.unsupportedSchemaVersion,
            message:
                'unsupported schema_version $schemaVersion '
                '(supported: 1..$supportedEventSchemaVersion)',
          ),
        );
        continue;
      }

      final LedgerEvent event;
      try {
        event = decodeEvent(raw);
      } on UnsupportedEventSchemaVersionException catch (error) {
        rejections.add(
          ImportRejection(
            eventId: eventId,
            reason: ImportRejectionReason.unsupportedSchemaVersion,
            message: error.message,
          ),
        );
        continue;
      } on FormatException catch (error) {
        rejections.add(
          ImportRejection(
            eventId: eventId,
            reason: ImportRejectionReason.malformedEvent,
            message: error.message,
          ),
        );
        continue;
      } on ArgumentError catch (error) {
        rejections.add(
          ImportRejection(
            eventId: eventId,
            reason: ImportRejectionReason.malformedEvent,
            message: error.toString(),
          ),
        );
        continue;
      }

      if (existingIds.contains(event.eventId) ||
          acceptedIds.contains(event.eventId)) {
        final String incomingHash = computeLedgerEventContentHash(raw);
        final String? existingHash =
            existingHashes[event.eventId] ?? acceptedHashes[event.eventId];
        if (existingHash != null && existingHash != incomingHash) {
          conflicts.add(
            ImportConflict(
              deviceId: event.deviceId,
              seq: event.seq,
              existingEventId: event.eventId,
              incomingEventId: event.eventId,
              existingSource: 'content_mismatch',
            ),
          );
        }
        continue;
      }

      final targetOwner = target.eventIdForSequence(event.deviceId, event.seq);
      if (targetOwner != null && targetOwner != event.eventId) {
        conflicts.add(
          ImportConflict(
            deviceId: event.deviceId,
            seq: event.seq,
            existingEventId: targetOwner,
            incomingEventId: event.eventId,
            existingSource: 'target',
          ),
        );
        continue;
      }

      final seqKey = '${event.deviceId}\u0000${event.seq}';
      final batchOwner = seqOwners[seqKey];
      if (batchOwner != null && batchOwner != event.eventId) {
        conflicts.add(
          ImportConflict(
            deviceId: event.deviceId,
            seq: event.seq,
            existingEventId: batchOwner,
            incomingEventId: event.eventId,
            existingSource: 'batch',
          ),
        );
        continue;
      }

      accepted.add(event);
      acceptedIds.add(event.eventId);
      acceptedHashes[event.eventId] = computeLedgerEventContentHash(raw);
      seqOwners[seqKey] = event.eventId;
    }

    final inserted = accepted.isEmpty
        ? 0
        : target.appendImportedBatch(accepted);
    final duplicateEvents =
        bundle.events.length - inserted - conflicts.length - rejections.length;
    final contentHash = manifest.contentHash;
    final batchId = 'import-${contentHash.substring('sha256:'.length)}';
    final importedAtValue = (importedAt ?? DateTime.now()).toUtc();
    final recorder = batchRecorder;
    final batchRecorded = recorder == null
        ? false
        : recorder.recordImportBatch(
            batchId: batchId,
            source: manifest.deviceId == null
                ? 'ledger-export'
                : 'ledger-export:${manifest.deviceId}',
            eventCount: bundle.events.length,
            duplicateCount: duplicateEvents,
            contentHash: contentHash,
            importedAt: importedAtValue,
          );

    return ImportReport(
      batchId: batchId,
      storeId: manifest.storeId,
      sourceDeviceId: manifest.deviceId,
      exportedAt: manifest.exportedAt,
      importedAt: importedAtValue,
      totalEvents: bundle.events.length,
      importedEvents: inserted,
      duplicateEvents: duplicateEvents,
      conflictEvents: conflicts.length,
      rejectedEvents: rejections.length,
      rangeFrom: manifest.rangeFrom,
      rangeTo: manifest.rangeTo,
      contentHash: contentHash,
      batchRecorded: batchRecorded,
      conflicts: List<ImportConflict>.unmodifiable(conflicts),
      rejections: List<ImportRejection>.unmodifiable(rejections),
    );
  }
}

Iterable<String> _rawEventIds(List<Map<String, Object?>> events) sync* {
  for (final raw in events) {
    final eventId = raw['event_id'];
    if (eventId is String && eventId.isNotEmpty) {
      yield eventId;
    }
  }
}
