import 'dart:convert';

import '../event.dart';
import '../projections/projection_support.dart';
import 'export_manifest.dart';

/// 可校验、可序列化的账本导出包。
///
/// 导出包由 manifest 与原始事件 JSON 列表组成。导入方通过
/// [LedgerExportBundle.fromJson] 解析时必须先通过内容哈希与事件数量校验；
/// [verifyIntegrity] 也可在手工构造后显式调用。
final class LedgerExportBundle {
  LedgerExportBundle._({
    required this.manifest,
    required List<Map<String, Object?>> events,
  }) : events = List<Map<String, Object?>>.unmodifiable(
         events.map((event) => Map<String, Object?>.unmodifiable(event)),
       );

  /// 从事件集合创建导出包。
  ///
  /// 事件会按 HLC 全序排序，并按 `event_id` 去重；同一 `event_id` 出现
  /// 不同内容时抛出 [LedgerExportException]。[rangeFrom]/[rangeTo] 仅记录
  /// 在 manifest 中，调用方（如 [LedgerExporter]）负责按时间范围过滤事件。
  factory LedgerExportBundle.create({
    required String storeId,
    String? deviceId,
    required Iterable<DomainEvent> events,
    DateTime? exportedAt,
    DateTime? rangeFrom,
    DateTime? rangeTo,
  }) {
    final normalized = _normalizeEvents(events, storeId: storeId);
    final eventsJson = normalized
        .map(_domainEventToJson)
        .toList(growable: false);
    final vector = <String, int>{};
    for (final event in normalized) {
      final current = vector[event.deviceId] ?? 0;
      if (event.seq > current) {
        vector[event.deviceId] = event.seq;
      }
    }
    return LedgerExportBundle._(
      manifest: LedgerExportManifest(
        storeId: storeId,
        deviceId: deviceId,
        exportedAt: (exportedAt ?? DateTime.now()).toUtc(),
        rangeFrom: rangeFrom?.toUtc(),
        rangeTo: rangeTo?.toUtc(),
        eventCount: eventsJson.length,
        contentHash: computeLedgerExportContentHash(eventsJson),
        vector: vector,
      ),
      events: eventsJson,
    );
  }

  /// 从 JSON 映射解析导出包，并立即校验事件数量与内容哈希。
  factory LedgerExportBundle.fromJson(Map<String, Object?> json) {
    final manifestJson = json['manifest'];
    if (manifestJson is! Map) {
      throw LedgerExportException('export bundle manifest must be a map');
    }
    final eventsJson = json['events'];
    if (eventsJson is! List) {
      throw LedgerExportException('export bundle events must be a list');
    }
    final events = <Map<String, Object?>>[];
    for (final raw in eventsJson) {
      if (raw is! Map) {
        throw LedgerExportException(
          'export bundle events entries must be maps',
        );
      }
      events.add(Map<String, Object?>.from(raw));
    }
    final bundle = LedgerExportBundle._(
      manifest: LedgerExportManifest.fromJson(
        Map<String, Object?>.from(manifestJson),
      ),
      events: events,
    );
    bundle.verifyIntegrity();
    return bundle;
  }

  /// 导出 manifest。
  final LedgerExportManifest manifest;

  /// 原始事件 JSON 列表，保持导出时的确定性顺序。
  final List<Map<String, Object?>> events;

  /// 校验 manifest 中的事件数量与内容哈希是否与实际事件一致。
  void verifyIntegrity() {
    if (events.length != manifest.eventCount) {
      throw LedgerExportException(
        'manifest event_count ${manifest.eventCount} does not match '
        '${events.length} exported events',
      );
    }
    final actualHash = computeLedgerExportContentHash(events);
    if (actualHash != manifest.contentHash) {
      throw LedgerExportException(
        'export content hash mismatch: manifest ${manifest.contentHash}, '
        'actual $actualHash',
      );
    }
  }

  /// 把导出包中的原始 JSON 解析为领域事件。
  List<LedgerEvent> decodeEvents() =>
      events.map(LedgerEvent.fromJson).toList(growable: false);

  Map<String, Object?> toJson() => <String, Object?>{
    'manifest': manifest.toJson(),
    'events': events,
  };

  /// 序列化为 JSON 文本，便于写入备份文件。
  String encode() => jsonEncode(toJson());
}

List<DomainEvent> _normalizeEvents(
  Iterable<DomainEvent> events, {
  required String storeId,
}) {
  final byId = <String, DomainEvent>{};
  for (final event in events) {
    if (event.storeId != storeId) {
      throw LedgerExportException(
        'event ${event.eventId} belongs to store ${event.storeId}, '
        'expected $storeId',
      );
    }
    final existing = byId[event.eventId];
    if (existing != null) {
      final existingJson = jsonEncode(
        canonicalProjectionJson(_domainEventToJson(existing)),
      );
      final incomingJson = jsonEncode(
        canonicalProjectionJson(_domainEventToJson(event)),
      );
      if (existingJson != incomingJson) {
        throw LedgerExportException(
          'duplicate event_id ${event.eventId} with different content',
        );
      }
      continue;
    }
    byId[event.eventId] = event;
  }
  final sorted = byId.values.toList(growable: false);
  sorted.sort(compareDomainEvents);
  return sorted;
}

Map<String, Object?> _domainEventToJson(DomainEvent event) => <String, Object?>{
  'event_id': event.eventId,
  'store_id': event.storeId,
  'device_id': event.deviceId,
  'seq': event.seq,
  'type': event.type,
  'schema_version': event.schemaVersion,
  'hlc': event.hlc.toJson(),
  'occurred_at': event.occurredAt.toUtc().toIso8601String(),
  'received_at': event.receivedAt.toUtc().toIso8601String(),
  'payload': event.payload,
};
