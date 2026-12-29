import 'package:ledger_sqlite/ledger_sqlite.dart';

import 'sqlite_sync_ledger.dart';

/// 店主机服务端账本：存储读写委托给共享客户端账本，投影派生量只从事件账本计算。
///
/// SqliteProjectionStore.projectionName 是全局常量 'ledger'，同一 SQLite 文件上
/// 不能让服务端再建第二个投影存储，否则服务端快照与客户端恢复会互相覆盖。
final class ServerAuthoritativeSyncLedger implements SyncLedger {
  ServerAuthoritativeSyncLedger({
    required this.eventStore,
    required this.delegate,
  });

  final SqliteEventStore eventStore;
  final SqliteSyncLedger delegate;

  @override
  String get storeId => delegate.storeId;

  @override
  String get deviceId => delegate.deviceId;

  @override
  VersionVector currentVector() => eventStore.currentVector();

  @override
  VersionVector contiguousVector() => eventStore.contiguousVector();

  @override
  Map<String, List<SyncSeqGap>> gapRanges() {
    final result = <String, List<SyncSeqGap>>{};
    for (final deviceId in eventStore.deviceIds()) {
      final gaps = eventStore.gapRangesForDevice(deviceId);
      if (gaps.isNotEmpty) {
        result[deviceId] = gaps;
      }
    }
    return result;
  }

  @override
  Hlc? currentHlcWatermark() => eventStore.currentHlcWatermark();

  @override
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  }) => delegate.eventsInRanges(ranges, limit: limit);

  @override
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500}) =>
      delegate.eventsAfter(vector, limit: limit);

  @override
  int appendBatch(Iterable<LedgerEvent> events) => delegate.appendBatch(events);

  @override
  LedgerProjectionSnapshot? latestSnapshot() {
    if (eventStore.count() == 0) {
      return null;
    }
    const int pageSize = 500;
    Hlc? cursor;
    final List<LedgerEvent> events = <LedgerEvent>[];
    while (true) {
      final page = eventStore.eventsByHlc(after: cursor, limit: pageSize);
      events.addAll(page);
      if (page.length < pageSize) {
        break;
      }
      cursor = page.last.hlc;
    }
    final projection = LedgerProjection.rebuild(events);
    return projection.snapshot();
  }

  @override
  void restoreSnapshot(LedgerProjectionSnapshot snapshot) =>
      delegate.restoreSnapshot(snapshot);
}
