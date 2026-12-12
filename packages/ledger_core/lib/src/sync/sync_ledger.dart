import '../event.dart';
import '../hlc.dart';
import '../projections/projection_snapshot.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;

/// 某台设备的一段 seq 缺口（闭区间）。
///
/// 版本向量的最大值无法表达「最大 seq 之前缺了哪些事件」，缺口模型
/// 单独记录每台设备的缺失区间，供同步补拉与投影回放使用。
final class SyncSeqGap {
  const SyncSeqGap({
    required this.deviceId,
    required this.startSeq,
    required this.endSeq,
  });

  factory SyncSeqGap.fromJson(Map<String, Object?> json) {
    final deviceId = json['device_id'];
    final startSeq = json['start_seq'];
    final endSeq = json['end_seq'];
    if (deviceId is! String ||
        deviceId.isEmpty ||
        startSeq is! int ||
        endSeq is! int ||
        startSeq < 1 ||
        endSeq < startSeq) {
      throw const FormatException('invalid sync seq gap');
    }
    return SyncSeqGap(deviceId: deviceId, startSeq: startSeq, endSeq: endSeq);
  }

  final String deviceId;
  final int startSeq;
  final int endSeq;

  bool contains(int seq) => seq >= startSeq && seq <= endSeq;

  int get length => endSeq - startSeq + 1;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'start_seq': startSeq,
    'end_seq': endSeq,
  };

  @override
  bool operator ==(Object other) {
    return other is SyncSeqGap &&
        other.deviceId == deviceId &&
        other.startSeq == startSeq &&
        other.endSeq == endSeq;
  }

  @override
  int get hashCode => Object.hash(deviceId, startSeq, endSeq);

  @override
  String toString() => '$deviceId:[$startSeq-$endSeq]';
}

/// 同步协议对本地账本的最小依赖。
///
/// 实现可以是内存账本、SQLite 事件存储加投影存储，或其他后端；协议层
/// 不直接依赖具体存储。实现必须保证：
///
/// - [currentVector] 返回每台设备已存储的最大 seq；
/// - [contiguousVector] 返回每台设备从 seq 1 起连续存在的前缀水位；
/// - [gapRanges] 返回最大 seq 之前已知的缺失区间；
/// - [eventsAfter] 只返回版本向量未覆盖的事件，按 `(device_id, seq)` 升序；
/// - [eventsInRanges] 按指定缺口区间返回事件，供对端补拉；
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

  /// 连续前缀水位：设备 ID -> 从 seq 1 起连续存在的最大的 N；空为 0。
  VersionVector contiguousVector();

  /// 本端已知缺口区间，按设备分组。
  Map<String, List<SyncSeqGap>> gapRanges();

  /// 本地已见最大 HLC 水位；空账本返回 null。
  Hlc? currentHlcWatermark();

  /// 返回版本向量未覆盖的事件，最多 [limit] 条。
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500});

  /// 返回指定设备/seq 区间内的事件，供同步补拉，最多 [limit] 条。
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  });

  /// 批量写入事件，返回实际插入行数（重复事件不计数）。
  int appendBatch(Iterable<LedgerEvent> events);

  /// 导出当前投影快照；没有可导出的快照（例如空账本）时返回 null。
  LedgerProjectionSnapshot? latestSnapshot();

  /// 安装对端快照作为本地投影基线。
  void restoreSnapshot(LedgerProjectionSnapshot snapshot);
}
