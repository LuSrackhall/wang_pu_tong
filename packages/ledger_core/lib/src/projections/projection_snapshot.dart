import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../hlc.dart';
import 'projection_support.dart';

/// 账本投影的完整快照。
///
/// 快照只用于加速恢复；事件账本始终是权威数据源。快照携带已应用的最大
/// HLC 水位与版本向量，恢复时按版本向量补齐快照未覆盖的事件。
final class LedgerProjectionSnapshot {
  LedgerProjectionSnapshot({
    required this.schemaVersion,
    required this.watermark,
    required Map<String, int> vector,
    Map<String, int> baseVector = const <String, int>{},
    this.appliedEventCount = 0,
    required Map<String, Object?> state,
  }) : vector = Map<String, int>.unmodifiable(vector),
       baseVector = Map<String, int>.unmodifiable(baseVector),
       state = Map<String, Object?>.unmodifiable(state);

  /// 当前投影快照 schema 版本。
  ///
  /// v2：库存盘点差额语义修复（adjust 增量路径改为全量重建），旧快照
  /// 可能固化了错误库存值，升级后必须失效重算。
  /// v4：库存模型重构回退 W1–W4 包装形态投影后的新基线。
  /// v5：库存模型重构库存单位核心模型（StockUnitProjection 快照节）。
  /// v6：库存模型重构拆箱单投影（StockUnitProjection 的 stock_unpacks 快照节）。
  /// v7：库存模型重构进货单与店铺设置投影（purchases / settings 快照节）。
  /// v8：店铺设置投影按 HLC 决胜（value_versions 快照节）。
  /// v9：同款组 groupId 与 stock.unit.group.joined/left 事件（stock_units 快照节）。
  /// v10：StockUnitProjection 新增 stock_unit_deleted 墓碑节。
  /// v11：冲突拆箱单不再生成且持久化冲突抑制集合（stock_units 快照节 conflict_unpack_event_ids 与 stock_units.pairs[].last_hlc）。
  /// v12：stock_units 快照节移除 product_id 字段，身份链路收敛为 stock_unit_id / group_id。
  static const int currentSchemaVersion = 12;

  final int schemaVersion;
  final Hlc? watermark;
  final Map<String, int> vector;

  /// 快照生成时的基线向量（仅内存溯源，不参与线路序列化）。
  final Map<String, int> baseVector;

  final int appliedEventCount;
  final Map<String, Object?> state;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': schemaVersion,
    'watermark': watermark?.toJson(),
    'vector': <String, Object?>{
      for (final entry in vector.entries) entry.key: entry.value,
    },
    'applied_event_count': appliedEventCount,
    'state': state,
  };

  factory LedgerProjectionSnapshot.fromJson(Map<String, Object?> json) {
    final schemaVersion = json['schema_version'];
    if (schemaVersion is! int) {
      throw const FormatException('projection snapshot schema_version missing');
    }
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException(
        'unsupported projection snapshot schema_version $schemaVersion '
        '(supported: $currentSchemaVersion)',
      );
    }
    final watermarkJson = json['watermark'];
    final vectorJson = json['vector'];
    final stateJson = json['state'];
    if (stateJson is! Map) {
      throw const FormatException('projection snapshot state must be a map');
    }
    return LedgerProjectionSnapshot(
      schemaVersion: schemaVersion,
      watermark: watermarkJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(watermarkJson))
          : null,
      vector: <String, int>{
        if (vectorJson is Map)
          for (final entry in vectorJson.entries)
            entry.key.toString(): (entry.value as num).toInt(),
      },
      appliedEventCount: json['applied_event_count'] is int
          ? json['applied_event_count'] as int
          : 0,
      state: Map<String, Object?>.from(stateJson),
    );
  }

  /// 快照内容的稳定 SHA-256 摘要。
  String get contentHash => sha256
      .convert(utf8.encode(jsonEncode(canonicalProjectionJson(toJson()))))
      .toString();
}
