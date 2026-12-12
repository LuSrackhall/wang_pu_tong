import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../projections/projection_support.dart';

/// 账本导出文件的格式标识。
const String ledgerExportFormat = 'wang_pu_tong.ledger_export';

/// 当前支持的账本导出格式版本。
const int ledgerExportFormatVersion = 1;

final RegExp _sha256Pattern = RegExp(r'^sha256:[0-9a-f]{64}$');

/// 计算导出事件 JSON 列表的稳定 SHA-256 内容摘要。
///
/// 事件按原样参与哈希，映射键会先做确定性排序，因此同一份事件集合无论
/// 序列化顺序如何都会得到相同摘要。返回值带 `sha256:` 前缀，便于 manifest
/// 明确标注哈希算法。
String computeLedgerExportContentHash(Iterable<Map<String, Object?>> events) {
  final canonical = canonicalProjectionJson(events.toList(growable: false));
  final digest = sha256.convert(utf8.encode(jsonEncode(canonical)));
  return 'sha256:$digest';
}

/// 导出或解析账本导出文件时的格式错误。
final class LedgerExportException extends FormatException {
  LedgerExportException(super.message);
}

/// 导出文件的 manifest：来源、时间范围、事件数量、内容哈希与版本向量。
///
/// manifest 与事件列表一起构成可校验的导出包；导入方必须先校验内容哈希，
/// 再开始写入，避免把截断或篡改的文件当作完整账本恢复。
final class LedgerExportManifest {
  LedgerExportManifest({
    required this.storeId,
    this.deviceId,
    required this.exportedAt,
    this.rangeFrom,
    this.rangeTo,
    required this.eventCount,
    required this.contentHash,
    Map<String, int> vector = const <String, int>{},
  }) : vector = Map<String, int>.unmodifiable(vector);

  factory LedgerExportManifest.fromJson(Map<String, Object?> json) {
    if (json['format'] != ledgerExportFormat) {
      throw LedgerExportException(
        'export manifest format must be "$ledgerExportFormat", '
        'got "${json['format']}"',
      );
    }
    final formatVersion = json['format_version'];
    if (formatVersion is! int || formatVersion != ledgerExportFormatVersion) {
      throw LedgerExportException(
        'unsupported export format_version $formatVersion '
        '(supported: $ledgerExportFormatVersion)',
      );
    }

    final storeId = _requireString(json, 'store_id');
    final rawDeviceId = json['device_id'];
    final String? deviceId;
    if (rawDeviceId == null) {
      deviceId = null;
    } else if (rawDeviceId is String && rawDeviceId.trim().isNotEmpty) {
      deviceId = rawDeviceId;
    } else {
      throw LedgerExportException('device_id must be a non-empty string');
    }

    final eventCount = json['event_count'];
    if (eventCount is! int || eventCount < 0) {
      throw LedgerExportException('event_count must be a non-negative integer');
    }
    final contentHash = _requireString(json, 'content_hash');
    if (!_sha256Pattern.hasMatch(contentHash)) {
      throw LedgerExportException(
        'content_hash must be a sha256 digest, got "$contentHash"',
      );
    }

    final rawVector = json['vector'];
    if (rawVector is! Map) {
      throw LedgerExportException('vector must be a map');
    }
    final vector = <String, int>{};
    for (final entry in rawVector.entries) {
      final deviceIdKey = entry.key;
      final seq = entry.value;
      if (deviceIdKey is! String || deviceIdKey.trim().isEmpty) {
        throw LedgerExportException('vector keys must be non-empty strings');
      }
      if (seq is! int || seq < 0) {
        throw LedgerExportException(
          'vector value for "$deviceIdKey" must be a non-negative integer',
        );
      }
      vector[deviceIdKey] = seq;
    }

    return LedgerExportManifest(
      storeId: storeId,
      deviceId: deviceId,
      exportedAt: _requireDateTime(json, 'exported_at'),
      rangeFrom: _optionalDateTime(json, 'range_from'),
      rangeTo: _optionalDateTime(json, 'range_to'),
      eventCount: eventCount,
      contentHash: contentHash,
      vector: vector,
    );
  }

  /// 导出所属店铺 ID。
  final String storeId;

  /// 生成导出文件的设备 ID；仅作审计信息，可为空。
  final String? deviceId;

  /// 导出发生时间。
  final DateTime exportedAt;

  /// 按时间范围导出时的起始时间（含），全量导出为 null。
  final DateTime? rangeFrom;

  /// 按时间范围导出时的结束时间（含），全量导出为 null。
  final DateTime? rangeTo;

  /// 导出包内的事件数量。
  final int eventCount;

  /// 对导出事件列表计算的 SHA-256 内容摘要，格式为 `sha256:<hex>`。
  final String contentHash;

  /// 导出事件集合的版本向量：设备 ID -> 最大 seq。
  final Map<String, int> vector;

  Map<String, Object?> toJson() => <String, Object?>{
    'format': ledgerExportFormat,
    'format_version': ledgerExportFormatVersion,
    'store_id': storeId,
    'device_id': deviceId,
    'exported_at': exportedAt.toUtc().toIso8601String(),
    'range_from': rangeFrom?.toUtc().toIso8601String(),
    'range_to': rangeTo?.toUtc().toIso8601String(),
    'event_count': eventCount,
    'content_hash': contentHash,
    'vector': <String, Object?>{
      for (final entry in vector.entries) entry.key: entry.value,
    },
  };
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw LedgerExportException('$key must be a non-empty string');
  }
  return value;
}

DateTime _requireDateTime(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw LedgerExportException('$key must be an ISO-8601 string');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw LedgerExportException(
      '$key must be an ISO-8601 string, got "$value"',
    );
  }
  return parsed.toUtc();
}

DateTime? _optionalDateTime(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is! String || value.trim().isEmpty) {
    throw LedgerExportException('$key must be an ISO-8601 string or null');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw LedgerExportException(
      '$key must be an ISO-8601 string, got "$value"',
    );
  }
  return parsed.toUtc();
}
