import '../event.dart';

/// Handshake exchanged at the start of a spike sync session.
class SyncHello {
  const SyncHello({
    required this.storeId,
    required this.deviceId,
    required this.vector,
  });

  factory SyncHello.fromJson(Map<String, Object?> json) {
    final rawVector = json['vector']! as Map<String, Object?>;
    return SyncHello(
      storeId: json['store_id'] as String,
      deviceId: json['device_id'] as String,
      vector: <String, int>{
        for (final entry in rawVector.entries)
          entry.key: (entry.value as num).toInt(),
      },
    );
  }

  final String storeId;
  final String deviceId;
  final VersionVector vector;

  Map<String, Object?> toJson(String type) => <String, Object?>{
    'type': type,
    'store_id': storeId,
    'device_id': deviceId,
    'vector': vector,
  };
}

/// Outcome of a completed sync session.
class SyncResult {
  const SyncResult({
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
  List<StoredEvent> events, {
  String type = 'events',
}) {
  return <String, Object?>{
    'type': type,
    'events': events.map((event) => event.toJson()).toList(growable: false),
  };
}

List<StoredEvent> decodeEventsMessage(Map<String, Object?> message) {
  final rawEvents = message['events']! as List<Object?>;
  return rawEvents
      .map((raw) => StoredEvent.fromJson(raw! as Map<String, Object?>))
      .toList(growable: false);
}

/// Returns why [event] must be rejected from a store whose id is [storeId],
/// or null when the event may be accepted.
String? eventRejectionCode(StoredEvent event, {required String storeId}) {
  if (event.storeId != storeId) {
    return 'foreign_store';
  }
  if (event.schemaVersion > supportedEventSchemaVersion) {
    return 'unsupported_schema_version';
  }
  return null;
}
