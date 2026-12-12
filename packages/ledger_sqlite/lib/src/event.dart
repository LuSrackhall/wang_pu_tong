import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// Highest event schema version this ledger build understands.
const int supportedEventSchemaVersion = 1;

/// Generates a UUIDv7 event identifier (time-ordered).
String newEventId() => _uuid.v7();

/// Hybrid logical clock value: physical milliseconds, logical counter, and
/// device id tie-break.
class Hlc implements Comparable<Hlc> {
  const Hlc({
    required this.physical,
    required this.logical,
    required this.deviceId,
  });

  factory Hlc.now({required String deviceId, Hlc? previous, DateTime? now}) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (previous == null || nowMs > previous.physical) {
      return Hlc(physical: nowMs, logical: 0, deviceId: deviceId);
    }
    return Hlc(
      physical: previous.physical,
      logical: previous.logical + 1,
      deviceId: deviceId,
    );
  }

  factory Hlc.fromJson(Map<String, Object?> json) {
    return Hlc(
      physical: (json['physical'] as num).toInt(),
      logical: (json['logical'] as num).toInt(),
      deviceId: json['device_id'] as String,
    );
  }

  final int physical;
  final int logical;
  final String deviceId;

  Map<String, Object?> toJson() => <String, Object?>{
    'physical': physical,
    'logical': logical,
    'device_id': deviceId,
  };

  @override
  int compareTo(Hlc other) {
    final physicalOrder = physical.compareTo(other.physical);
    if (physicalOrder != 0) {
      return physicalOrder;
    }
    final logicalOrder = logical.compareTo(other.logical);
    if (logicalOrder != 0) {
      return logicalOrder;
    }
    return deviceId.compareTo(other.deviceId);
  }

  @override
  String toString() => '$physical.$logical@$deviceId';
}

/// An immutable, append-only ledger event.
class StoredEvent {
  const StoredEvent({
    required this.eventId,
    required this.storeId,
    required this.deviceId,
    required this.seq,
    required this.type,
    required this.schemaVersion,
    required this.hlc,
    required this.occurredAt,
    required this.receivedAt,
    required this.payload,
  });

  factory StoredEvent.create({
    required String storeId,
    required String deviceId,
    required int seq,
    required String type,
    required Map<String, Object?> payload,
    Hlc? hlc,
    int schemaVersion = 1,
    String? eventId,
    DateTime? occurredAt,
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    return StoredEvent(
      eventId: eventId ?? newEventId(),
      storeId: storeId,
      deviceId: deviceId,
      seq: seq,
      type: type,
      schemaVersion: schemaVersion,
      hlc: hlc ?? Hlc.now(deviceId: deviceId, now: now),
      occurredAt: occurredAt ?? timestamp,
      receivedAt: timestamp,
      payload: payload,
    );
  }

  factory StoredEvent.fromJson(Map<String, Object?> json) {
    return StoredEvent(
      eventId: json['event_id'] as String,
      storeId: json['store_id'] as String,
      deviceId: json['device_id'] as String,
      seq: (json['seq'] as num).toInt(),
      type: json['type'] as String,
      schemaVersion: (json['schema_version'] as num).toInt(),
      hlc: Hlc.fromJson(json['hlc']! as Map<String, Object?>),
      occurredAt: DateTime.parse(json['occurred_at'] as String).toUtc(),
      receivedAt: DateTime.parse(json['received_at'] as String).toUtc(),
      payload: json['payload']! as Map<String, Object?>,
    );
  }

  final String eventId;
  final String storeId;
  final String deviceId;
  final int seq;
  final String type;
  final int schemaVersion;
  final Hlc hlc;
  final DateTime occurredAt;
  final DateTime receivedAt;
  final Map<String, Object?> payload;

  /// Copy of this event with only [receivedAt] replaced.
  StoredEvent copyWithReceivedAt(DateTime receivedAt) {
    return StoredEvent(
      eventId: eventId,
      storeId: storeId,
      deviceId: deviceId,
      seq: seq,
      type: type,
      schemaVersion: schemaVersion,
      hlc: hlc,
      occurredAt: occurredAt,
      receivedAt: receivedAt,
      payload: payload,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'event_id': eventId,
    'store_id': storeId,
    'device_id': deviceId,
    'seq': seq,
    'type': type,
    'schema_version': schemaVersion,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    'received_at': receivedAt.toUtc().toIso8601String(),
    'payload': payload,
  };
}

/// Device id to highest sequence observed for that device.
typedef VersionVector = Map<String, int>;
