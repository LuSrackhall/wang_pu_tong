import '../event.dart';

/// Handshake exchanged at the start of a spike sync session.
class SpikeSyncHello {
  const SpikeSyncHello({
    required this.storeId,
    required this.deviceId,
    required this.vector,
    this.hlcWatermark,
  });

  factory SpikeSyncHello.fromJson(Map<String, Object?> json) {
    final rawVector = json['vector']! as Map<String, Object?>;
    final rawWatermark = json['hlc_watermark'];
    return SpikeSyncHello(
      storeId: json['store_id'] as String,
      deviceId: json['device_id'] as String,
      vector: <String, int>{
        for (final entry in rawVector.entries)
          entry.key: (entry.value as num).toInt(),
      },
      hlcWatermark: rawWatermark is Map
          ? Hlc.fromJson(Map<String, Object?>.from(rawWatermark))
          : null,
    );
  }

  final String storeId;
  final String deviceId;
  final VersionVector vector;
  final Hlc? hlcWatermark;

  Map<String, Object?> toJson(String type) => <String, Object?>{
    'type': type,
    'store_id': storeId,
    'device_id': deviceId,
    'vector': vector,
    if (hlcWatermark != null) 'hlc_watermark': hlcWatermark!.toJson(),
  };
}

/// Outcome of a completed sync session.
class SpikeSyncResult {
  const SpikeSyncResult({
    required this.sent,
    required this.received,
    required this.duplicates,
    required this.duration,
  });

  final int sent;
  final int received;
  final int duplicates;
  final Duration duration;

  double get eventsPerSecond {
    final micros = duration.inMicroseconds;
    if (micros == 0) {
      return 0;
    }
    return (sent + received) * 1000000 / micros;
  }
}

Map<String, Object?> encodeEventsMessage(
  List<LedgerEvent> events, {
  String type = 'events',
}) {
  return <String, Object?>{
    'type': type,
    'events': events.map((event) => event.toJson()).toList(growable: false),
  };
}

Map<String, Object?> encodeEventJsonMessage(
  List<Map<String, Object?>> events, {
  String type = 'events',
}) {
  return <String, Object?>{'type': type, 'events': events};
}

/// 按线路原始 JSON 解码事件列表，不做 schema 校验。
List<Map<String, Object?>> decodeEventJsonList(Map<String, Object?> message) {
  final rawEvents = message['events'];
  if (rawEvents is! List) {
    throw const FormatException('events message must contain a list');
  }
  return <Map<String, Object?>>[
    for (final raw in rawEvents)
      if (raw is Map)
        Map<String, Object?>.from(raw)
      else
        throw const FormatException('event entry must be a map'),
  ];
}

List<LedgerEvent> decodeEventsMessage(Map<String, Object?> message) {
  return decodeEventJsonList(
    message,
  ).map(LedgerEvent.fromJson).toList(growable: false);
}

/// Returns why [event] must be rejected from a store whose id is [storeId],
/// or null when the event may be accepted.
String? eventRejectionCode(LedgerEvent event, {required String storeId}) {
  if (event.storeId != storeId) {
    return 'foreign_store';
  }
  if (!EventSchemaRegistry.isSupportedSchemaVersion(event.schemaVersion)) {
    return 'unsupported_schema_version';
  }
  final eventType = LedgerEventType.tryParse(event.type);
  if (eventType != null && event.schemaVersion != eventType.schemaVersion) {
    return 'unsupported_schema_version';
  }
  return null;
}

/// [eventRejectionCode] 的线路 JSON 版本，可在完整解析领域对象之前调用。
String? eventRejectionCodeForJson(
  Map<String, Object?> json, {
  required String storeId,
}) {
  if (json['store_id'] != storeId) {
    return 'foreign_store';
  }
  final schemaVersion = json['schema_version'];
  if (schemaVersion is! int ||
      !EventSchemaRegistry.isSupportedSchemaVersion(schemaVersion)) {
    return 'unsupported_schema_version';
  }
  final rawType = json['type'];
  final eventType = rawType is String
      ? LedgerEventType.tryParse(rawType)
      : null;
  if (eventType != null && schemaVersion != eventType.schemaVersion) {
    return 'unsupported_schema_version';
  }
  return null;
}
