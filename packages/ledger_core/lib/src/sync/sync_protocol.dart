import '../event.dart';
import '../hlc.dart';
import '../projections/projection_snapshot.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;

/// 本构建支持的同步协议版本。
///
/// 双方 Hello 中的 `protocol_version` 必须完全一致；不一致时同步在交换
/// 事件前以 `incompatible_protocol_version` 明确失败。
const int syncProtocolVersion = 1;

/// 同步协议消息类型（线路字符串）。
abstract final class SyncMessageType {
  static const String hello = 'sync.hello';
  static const String snapshot = 'sync.snapshot';
  static const String events = 'sync.events';
  static const String eventsDone = 'sync.events_done';
  static const String pushEvents = 'sync.push_events';
  static const String pushDone = 'sync.push_done';
  static const String ack = 'sync.ack';
  static const String error = 'sync.error';
}

/// 同步协议错误码。
enum SyncErrorCode {
  /// 双方协议版本不一致。
  incompatibleProtocolVersion('incompatible_protocol_version'),

  /// 双方不属于同一店铺。
  storeMismatch('store_mismatch'),

  /// 消息结构不合法。
  malformedMessage('malformed_message'),

  /// 收到当前阶段不该出现的消息类型。
  unexpectedMessage('unexpected_message'),

  /// 事件 schema 版本高于本构建支持范围。
  unsupportedSchemaVersion('unsupported_schema_version'),

  /// 事件类型不在本构建的类型表内。
  unsupportedEventType('unsupported_event_type'),

  /// 事件属于其他店铺，拒绝写入。
  foreignStoreEvent('foreign_store_event'),

  /// 快照内容哈希校验失败。
  snapshotHashMismatch('snapshot_hash_mismatch'),

  /// 快照 schema 版本不受支持。
  snapshotSchemaUnsupported('snapshot_schema_unsupported'),

  /// 传输通道已关闭或中断。
  transportClosed('transport_closed'),

  /// 对端通过 `sync.error` 报告的未分类错误。
  remoteError('remote_error');

  const SyncErrorCode(this.wireName);

  /// 线路上的错误码字符串。
  final String wireName;

  /// 按线路错误码查找；未知错误码返回 null。
  static SyncErrorCode? tryParse(String wireName) {
    for (final code in values) {
      if (code.wireName == wireName) {
        return code;
      }
    }
    return null;
  }
}

/// 同步协议异常。
final class SyncException implements Exception {
  const SyncException(
    this.code,
    this.message, {
    this.details = const <String, Object?>{},
  });

  final SyncErrorCode code;
  final String message;
  final Map<String, Object?> details;

  @override
  String toString() => 'SyncException(${code.wireName}): $message';
}

/// 同步握手 Hello。
///
/// 双方交换各自的店铺、设备、协议版本、版本向量与 HLC 水位；接收方据此
/// 计算对端缺失的事件集合。
final class SyncHello {
  const SyncHello({
    required this.sessionId,
    required this.storeId,
    required this.deviceId,
    required this.vector,
    this.protocolVersion = syncProtocolVersion,
    this.hlcWatermark,
    this.snapshotSupported = true,
  });

  factory SyncHello.fromJson(Map<String, Object?> json) {
    final sessionId = _requireString(json, 'session_id');
    final protocolVersion = _requireInt(json, 'protocol_version');
    if (protocolVersion < 1) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'protocol_version must be positive',
      );
    }
    final rawWatermark = json['hlc_watermark'];
    Hlc? hlcWatermark;
    if (rawWatermark != null) {
      if (rawWatermark is! Map) {
        throw const SyncException(
          SyncErrorCode.malformedMessage,
          'hlc_watermark must be a map',
        );
      }
      try {
        hlcWatermark = Hlc.fromJson(Map<String, Object?>.from(rawWatermark));
      } on FormatException catch (error) {
        throw SyncException(
          SyncErrorCode.malformedMessage,
          'invalid hlc_watermark: ${error.message}',
        );
      }
    }
    final snapshotSupported = json['snapshot_supported'];
    if (snapshotSupported != null && snapshotSupported is! bool) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'snapshot_supported must be a boolean',
      );
    }
    return SyncHello(
      sessionId: sessionId,
      storeId: _requireString(json, 'store_id'),
      deviceId: _requireString(json, 'device_id'),
      protocolVersion: protocolVersion,
      vector: _parseVector(json['vector'], 'vector'),
      hlcWatermark: hlcWatermark,
      snapshotSupported: snapshotSupported is bool ? snapshotSupported : true,
    );
  }

  final String sessionId;
  final String storeId;
  final String deviceId;
  final int protocolVersion;
  final VersionVector vector;
  final Hlc? hlcWatermark;
  final bool snapshotSupported;

  /// 校验对端协议版本与本端兼容；不兼容时抛出明确错误。
  void ensureCompatible({int localProtocolVersion = syncProtocolVersion}) {
    if (protocolVersion != localProtocolVersion) {
      throw SyncException(
        SyncErrorCode.incompatibleProtocolVersion,
        'sync protocol version mismatch: local $localProtocolVersion, '
        'remote $protocolVersion',
        details: <String, Object?>{
          'local_protocol_version': localProtocolVersion,
          'remote_protocol_version': protocolVersion,
        },
      );
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'type': SyncMessageType.hello,
    'session_id': sessionId,
    'protocol_version': protocolVersion,
    'store_id': storeId,
    'device_id': deviceId,
    'vector': _vectorToJson(vector),
    if (hlcWatermark != null) 'hlc_watermark': hlcWatermark!.toJson(),
    'snapshot_supported': snapshotSupported,
  };
}

/// 一批按 `(device_id, seq)` 升序发送的事件。
final class SyncBatch {
  const SyncBatch({
    required this.sessionId,
    required this.batchIndex,
    required this.events,
    required this.hasMore,
  });

  factory SyncBatch.fromJson(
    Map<String, Object?> json, {
    String? expectedSessionId,
  }) {
    final sessionId = _requireString(json, 'session_id');
    if (expectedSessionId != null && sessionId != expectedSessionId) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        'session_id mismatch: expected $expectedSessionId, got $sessionId',
      );
    }
    final batchIndex = _requireInt(json, 'batch_index');
    if (batchIndex < 0) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'batch_index must be non-negative',
      );
    }
    final hasMore = json['has_more'];
    if (hasMore is! bool) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'has_more must be a boolean',
      );
    }
    return SyncBatch(
      sessionId: sessionId,
      batchIndex: batchIndex,
      events: decodeSyncEvents(json['events']),
      hasMore: hasMore,
    );
  }

  final String sessionId;
  final int batchIndex;
  final List<LedgerEvent> events;
  final bool hasMore;

  Map<String, Object?> toJson({required String type}) => <String, Object?>{
    'type': type,
    'session_id': sessionId,
    'batch_index': batchIndex,
    'events': events.map((event) => event.toJson()).toList(growable: false),
    'has_more': hasMore,
  };
}

/// 事件发送结束消息。
final class SyncEventsDone {
  const SyncEventsDone({
    required this.sessionId,
    required this.batchCount,
    required this.eventCount,
  });

  factory SyncEventsDone.fromJson(Map<String, Object?> json) {
    return SyncEventsDone(
      sessionId: _requireString(json, 'session_id'),
      batchCount: _requireInt(json, 'batch_count'),
      eventCount: _requireInt(json, 'event_count'),
    );
  }

  final String sessionId;
  final int batchCount;
  final int eventCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': SyncMessageType.eventsDone,
    'session_id': sessionId,
    'batch_count': batchCount,
    'event_count': eventCount,
  };
}

/// 快照回拉消息。
///
/// 快照只用于加速恢复；事件账本仍然是权威数据源。接收方必须校验
/// `content_hash` 后才能把快照安装到本地投影。
final class SyncSnapshotMessage {
  const SyncSnapshotMessage({required this.sessionId, required this.snapshot});

  factory SyncSnapshotMessage.fromJson(Map<String, Object?> json) {
    final sessionId = _requireString(json, 'session_id');
    final rawSnapshot = json['snapshot'];
    if (rawSnapshot is! Map) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'snapshot must be a map',
      );
    }
    final snapshotJson = Map<String, Object?>.from(rawSnapshot);
    final schemaVersion = snapshotJson['schema_version'];
    if (schemaVersion is! int) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'snapshot schema_version must be an integer',
      );
    }
    if (schemaVersion != LedgerProjectionSnapshot.currentSchemaVersion) {
      throw SyncException(
        SyncErrorCode.snapshotSchemaUnsupported,
        'unsupported snapshot schema_version $schemaVersion '
        '(supported: ${LedgerProjectionSnapshot.currentSchemaVersion})',
        details: <String, Object?>{'schema_version': schemaVersion},
      );
    }
    final LedgerProjectionSnapshot snapshot;
    try {
      snapshot = LedgerProjectionSnapshot.fromJson(snapshotJson);
    } on FormatException catch (error) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        'invalid snapshot: ${error.message}',
      );
    }
    final expectedHash = _requireString(json, 'content_hash');
    if (expectedHash != snapshot.contentHash) {
      throw SyncException(
        SyncErrorCode.snapshotHashMismatch,
        'snapshot content hash mismatch: expected $expectedHash, '
        'actual ${snapshot.contentHash}',
        details: <String, Object?>{
          'expected_hash': expectedHash,
          'actual_hash': snapshot.contentHash,
        },
      );
    }
    return SyncSnapshotMessage(sessionId: sessionId, snapshot: snapshot);
  }

  final String sessionId;
  final LedgerProjectionSnapshot snapshot;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': SyncMessageType.snapshot,
    'session_id': sessionId,
    'snapshot': snapshot.toJson(),
    'content_hash': snapshot.contentHash,
  };
}

/// 单条被拒绝的事件及原因。
final class SyncRejectedEvent {
  const SyncRejectedEvent({
    required this.eventId,
    required this.code,
    required this.message,
  });

  factory SyncRejectedEvent.fromJson(Map<String, Object?> json) {
    return SyncRejectedEvent(
      eventId: json['event_id'] is String ? json['event_id']! as String : '',
      code: _requireString(json, 'code'),
      message: _requireString(json, 'message'),
    );
  }

  final String eventId;
  final String code;
  final String message;

  Map<String, Object?> toJson() => <String, Object?>{
    'event_id': eventId,
    'code': code,
    'message': message,
  };
}

/// 推送阶段确认。
final class SyncAck {
  const SyncAck({
    required this.sessionId,
    required this.vector,
    required this.accepted,
    required this.duplicates,
    required this.rejected,
  });

  factory SyncAck.fromJson(Map<String, Object?> json) {
    final rejectedJson = json['rejected'];
    final rejected = <SyncRejectedEvent>[];
    if (rejectedJson != null) {
      if (rejectedJson is! List) {
        throw const SyncException(
          SyncErrorCode.malformedMessage,
          'ack rejected must be a list',
        );
      }
      for (final raw in rejectedJson) {
        if (raw is! Map) {
          throw const SyncException(
            SyncErrorCode.malformedMessage,
            'ack rejected entries must be maps',
          );
        }
        rejected.add(
          SyncRejectedEvent.fromJson(Map<String, Object?>.from(raw)),
        );
      }
    }
    return SyncAck(
      sessionId: _requireString(json, 'session_id'),
      vector: _parseVector(json['vector'], 'vector'),
      accepted: _requireInt(json, 'accepted'),
      duplicates: _requireInt(json, 'duplicates'),
      rejected: List<SyncRejectedEvent>.unmodifiable(rejected),
    );
  }

  final String sessionId;
  final VersionVector vector;
  final int accepted;
  final int duplicates;
  final List<SyncRejectedEvent> rejected;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': SyncMessageType.ack,
    'session_id': sessionId,
    'vector': _vectorToJson(vector),
    'accepted': accepted,
    'duplicates': duplicates,
    'rejected': rejected.map((entry) => entry.toJson()).toList(growable: false),
  };
}

/// 同步会话结果。
final class SyncResult {
  const SyncResult({
    required this.sessionId,
    required this.received,
    required this.sent,
    required this.duplicateEvents,
    required this.rejected,
    required this.pullBatches,
    required this.pushBatches,
    required this.snapshotApplied,
    required this.complete,
    required this.peerVector,
    required this.missingPeerEvents,
    required this.duration,
  });

  final String sessionId;

  /// 拉取阶段实际写入本地的事件数。
  final int received;

  /// 推送阶段发送的事件数。
  final int sent;

  /// 拉取与推送合计的重复事件数。
  final int duplicateEvents;

  /// 推送阶段被对端拒绝的事件。
  final List<SyncRejectedEvent> rejected;

  final int pullBatches;
  final int pushBatches;
  final bool snapshotApplied;

  /// 拉取是否覆盖了对端 Hello 宣告的全部事件且无拒绝事件。
  final bool complete;

  /// 对端 Hello 宣告的版本向量（同步开始时）。
  final VersionVector peerVector;

  /// 拉取结束后仍缺失的对端事件数（seq 缺口合计），0 表示无缺口。
  final int missingPeerEvents;

  final Duration duration;

  double get eventsPerSecond {
    final micros = duration.inMicroseconds;
    if (micros == 0) {
      return 0;
    }
    return (received + sent) * 1000000 / micros;
  }
}

/// 把 [SyncHello] 等消息中的 vector JSON 转成线路格式。
Map<String, Object?> _vectorToJson(VersionVector vector) {
  return <String, Object?>{
    for (final entry in vector.entries) entry.key: entry.value,
  };
}

VersionVector _parseVector(Object? raw, String field) {
  if (raw is! Map) {
    throw SyncException(SyncErrorCode.malformedMessage, '$field must be a map');
  }
  final vector = <String, int>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || key.isEmpty) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        '$field keys must be non-empty strings',
      );
    }
    if (value is! int || value < 0) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        '$field values must be non-negative integers',
      );
    }
    vector[key] = value;
  }
  return vector;
}

/// 解码一批线路事件 JSON。
///
/// 未知事件类型、超出支持范围的 schema 版本会映射为带明确错误码的
/// [SyncException]，便于调用方定位不兼容的对端。
List<LedgerEvent> decodeSyncEvents(Object? raw) {
  if (raw is! List) {
    throw const SyncException(
      SyncErrorCode.malformedMessage,
      'events must be a list',
    );
  }
  final events = <LedgerEvent>[];
  for (final entry in raw) {
    if (entry is! Map) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'event entries must be maps',
      );
    }
    try {
      events.add(LedgerEvent.fromJson(Map<String, Object?>.from(entry)));
    } on UnsupportedEventSchemaVersionException catch (error) {
      throw SyncException(
        SyncErrorCode.unsupportedSchemaVersion,
        error.message,
        details: <String, Object?>{'supported_version': error.supported},
      );
    } on UnknownEventTypeException catch (error) {
      throw SyncException(
        SyncErrorCode.unsupportedEventType,
        error.message,
        details: <String, Object?>{'event_type': error.type},
      );
    } on FormatException catch (error) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        'malformed event: ${error.message}',
      );
    }
  }
  return events;
}

/// 解析对端 `sync.error` 消息为 [SyncException]。
SyncException syncExceptionFromMessage(Map<String, Object?> message) {
  final rawCode = message['code'];
  final code = rawCode is String
      ? SyncErrorCode.tryParse(rawCode) ?? SyncErrorCode.remoteError
      : SyncErrorCode.remoteError;
  final messageText = message['message'];
  final details = <String, Object?>{
    if (rawCode is String) 'remote_code': rawCode,
  };
  return SyncException(
    code,
    messageText is String && messageText.isNotEmpty
        ? messageText
        : 'remote sync error',
    details: details,
  );
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw SyncException(
      SyncErrorCode.malformedMessage,
      '$key must be a non-empty string',
    );
  }
  return value;
}

int _requireInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw SyncException(
      SyncErrorCode.malformedMessage,
      '$key must be an integer',
    );
  }
  return value;
}
