import 'package:ledger_sqlite/ledger_sqlite.dart';

/// 把 SQLite 事件存储与投影存储适配为同步协议账本。
final class SqliteSyncLedger implements SyncLedger {
  SqliteSyncLedger({
    required this.eventStore,
    required this.projectionStore,
    this.onProjectionChanged,
  });

  /// 使用事件存储创建默认适配器。
  factory SqliteSyncLedger.fromEventStore(
    SqliteEventStore eventStore, {
    void Function()? onProjectionChanged,
  }) {
    return SqliteSyncLedger(
      eventStore: eventStore,
      projectionStore: SqliteProjectionStore(eventStore),
      onProjectionChanged: onProjectionChanged,
    );
  }

  final SqliteEventStore eventStore;
  final SqliteProjectionStore projectionStore;
  final void Function()? onProjectionChanged;

  @override
  String get storeId => eventStore.meta('store_id') ?? '';

  @override
  String get deviceId => eventStore.meta('device_id') ?? '';

  @override
  VersionVector currentVector() {
    final snapshotVector = projectionStore.isBuilt
        ? projectionStore.projection.versionVector
        : const <String, int>{};
    return mergeSyncVectors(eventStore.currentVector(), snapshotVector);
  }

  @override
  VersionVector contiguousVector() {
    final base = projectionStore.isBuilt
        ? projectionStore.baseVector
        : const <String, int>{};
    final devices = <String>{...base.keys, ...eventStore.deviceIds()};
    final result = <String, int>{};
    for (final deviceId in devices) {
      final baseSeq = base[deviceId] ?? 0;
      final eventContiguous = eventStore.contiguousSeqForDevice(
        deviceId,
        afterSeq: baseSeq,
      );
      result[deviceId] = eventContiguous > baseSeq ? eventContiguous : baseSeq;
    }
    return result;
  }

  @override
  Map<String, List<SyncSeqGap>> gapRanges() {
    final base = projectionStore.isBuilt
        ? projectionStore.baseVector
        : const <String, int>{};
    final result = <String, List<SyncSeqGap>>{};
    for (final deviceId in eventStore.deviceIds()) {
      final gaps = eventStore.gapRangesForDevice(
        deviceId,
        afterSeq: base[deviceId] ?? 0,
      );
      if (gaps.isNotEmpty) {
        result[deviceId] = gaps;
      }
    }
    return result;
  }

  @override
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  }) {
    return eventStore.eventsInRanges(ranges, limit: limit);
  }

  @override
  Hlc? currentHlcWatermark() {
    final eventWatermark = eventStore.currentHlcWatermark();
    final projectionWatermark = projectionStore.isBuilt
        ? projectionStore.watermark
        : null;
    if (eventWatermark == null) {
      return projectionWatermark;
    }
    if (projectionWatermark == null) {
      return eventWatermark;
    }
    return eventWatermark.compareTo(projectionWatermark) >= 0
        ? eventWatermark
        : projectionWatermark;
  }

  @override
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500}) {
    return eventStore.eventsAfter(vector, limit: limit);
  }

  @override
  int appendBatch(Iterable<LedgerEvent> events) {
    final inserted = eventStore.appendBatch(
      events,
      assignLocalReceivedAt: true,
    );
    if (inserted > 0) {
      if (projectionStore.isBuilt) {
        projectionStore.refresh();
      } else {
        projectionStore.restore();
      }
      onProjectionChanged?.call();
    }
    return inserted;
  }

  @override
  LedgerProjectionSnapshot? latestSnapshot() {
    if (!projectionStore.isBuilt) {
      if (eventStore.count() == 0) {
        return null;
      }
      projectionStore.restore();
    }
    final snapshot = projectionStore.projection.snapshot();
    return snapshot.watermark == null ? null : snapshot;
  }

  @override
  void restoreSnapshot(LedgerProjectionSnapshot snapshot) {
    projectionStore.restoreFromSnapshot(snapshot);
    onProjectionChanged?.call();
  }
}
