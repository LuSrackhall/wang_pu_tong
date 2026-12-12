import '../event.dart';
import '../hlc.dart';
import '../projections/projection_snapshot.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;

/// 同步协议对本地账本的最小依赖。
///
/// 实现可以是内存账本、SQLite 事件存储加投影存储，或其他后端；协议层
/// 不直接依赖具体存储。实现必须保证：
///
/// - [eventsAfter] 只返回版本向量未覆盖的事件，按 `(device_id, seq)` 升序；
/// - [appendBatch] 对重复 `event_id` 幂等（返回实际插入行数）；
/// - [restoreSnapshot] 把快照安装为本地投影基线，不要求补齐快照之前的
///   全部历史事件。
abstract interface class SyncLedger {
  /// 本店铺 ID，用于握手校验。
  String get storeId;

  /// 本设备 ID。
  String get deviceId;

  /// 当前版本向量：设备 ID -> 已见最大 seq。
  VersionVector currentVector();

  /// 本地已见最大 HLC 水位；空账本返回 null。
  Hlc? currentHlcWatermark();

  /// 返回版本向量未覆盖的事件，最多 [limit] 条。
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500});

  /// 批量写入事件，返回实际插入行数（重复事件不计数）。
  int appendBatch(Iterable<LedgerEvent> events);

  /// 导出当前投影快照；没有可导出的快照（例如空账本）时返回 null。
  LedgerProjectionSnapshot? latestSnapshot();

  /// 安装对端快照作为本地投影基线。
  void restoreSnapshot(LedgerProjectionSnapshot snapshot);
}
