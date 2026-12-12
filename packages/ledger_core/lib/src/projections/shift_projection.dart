import '../event.dart';
import '../hlc.dart';
import 'projection_support.dart';

/// 班次投影记录。
final class ShiftRecord {
  ShiftRecord._({
    required this.shiftId,
    required String operatorId,
    required num openingCash,
    required DateTime openedAt,
    required String openedEventId,
    required Hlc? openedHlc,
  }) : _operatorId = operatorId,
       _openingCash = openingCash,
       _openedAt = openedAt,
       _openedEventId = openedEventId,
       _openedHlc = openedHlc;

  final String shiftId;

  String _operatorId;
  num _openingCash;
  DateTime _openedAt;
  String _openedEventId;
  Hlc? _openedHlc;

  bool _closed = false;
  DateTime? _closedAt;
  num? _closingCash;
  num? _reportedExpectedCash;
  num? _reportedVariance;
  String? _closedEventId;
  Hlc? _closedHlc;

  String get operatorId => _operatorId;
  num get openingCash => _openingCash;
  DateTime get openedAt => _openedAt;
  String get openedEventId => _openedEventId;
  Hlc? get openedHlc => _openedHlc;
  bool get closed => _closed;
  DateTime? get closedAt => _closedAt;
  num? get closingCash => _closingCash;
  num? get reportedExpectedCash => _reportedExpectedCash;
  num? get reportedVariance => _reportedVariance;
  String? get closedEventId => _closedEventId;

  Map<String, Object?> toJson() => <String, Object?>{
    'shift_id': shiftId,
    'operator_id': _operatorId,
    'opening_cash': _openingCash,
    'opened_at': _openedAt.toUtc().toIso8601String(),
    'opened_event_id': _openedEventId,
    'opened_hlc': _openedHlc?.toJson(),
    'closed': _closed,
    'closed_at': _closedAt?.toUtc().toIso8601String(),
    'closing_cash': _closingCash,
    'reported_expected_cash': _reportedExpectedCash,
    'reported_variance': _reportedVariance,
    'closed_event_id': _closedEventId,
    'closed_hlc': _closedHlc?.toJson(),
  };

  factory ShiftRecord.fromJson(Map<String, Object?> json) {
    final openedHlcJson = json['opened_hlc'];
    final closedHlcJson = json['closed_hlc'];
    final record = ShiftRecord._(
      shiftId: projectionString(json, 'shift_id'),
      operatorId: projectionString(json, 'operator_id'),
      openingCash: projectionNumber(json, 'opening_cash'),
      openedAt: DateTime.parse(projectionString(json, 'opened_at')).toUtc(),
      openedEventId: projectionString(json, 'opened_event_id'),
      openedHlc: openedHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(openedHlcJson))
          : null,
    );
    record._closed = json['closed'] == true;
    if (json['closed_at'] is String) {
      record._closedAt = DateTime.parse(json['closed_at'] as String).toUtc();
    }
    if (json['closing_cash'] is num) {
      record._closingCash = json['closing_cash'] as num;
    }
    if (json['reported_expected_cash'] is num) {
      record._reportedExpectedCash = json['reported_expected_cash'] as num;
    }
    if (json['reported_variance'] is num) {
      record._reportedVariance = json['reported_variance'] as num;
    }
    if (json['closed_event_id'] is String) {
      record._closedEventId = json['closed_event_id'] as String;
    }
    if (closedHlcJson is Map) {
      record._closedHlc = Hlc.fromJson(
        Map<String, Object?>.from(closedHlcJson),
      );
    }
    return record;
  }
}

/// 班次与日结投影：记录开班、关班以及关班时申报的现金与差异。
final class ShiftProjection {
  ShiftProjection();

  final Map<String, ShiftRecord> _shifts = <String, ShiftRecord>{};

  Map<String, ShiftRecord> get shifts =>
      Map<String, ShiftRecord>.unmodifiable(_shifts);

  List<ShiftRecord> get openShifts => List<ShiftRecord>.unmodifiable(
    _shifts.values.where((shift) => !shift.closed),
  );

  ShiftRecord? shift(String shiftId) => _shifts[shiftId];

  void apply(DomainEvent event) {
    switch (event.type) {
      case 'shift.opened':
        _applyOpened(event);
      case 'shift.closed':
        _applyClosed(event);
    }
  }

  ShiftRecord _ensureShift(String shiftId, DomainEvent event) {
    return _shifts.putIfAbsent(
      shiftId,
      () => ShiftRecord._(
        shiftId: shiftId,
        operatorId: '',
        openingCash: 0,
        openedAt: event.occurredAt,
        openedEventId: '',
        openedHlc: null,
      ),
    );
  }

  void _applyOpened(DomainEvent event) {
    final payload = event.payload;
    final shiftId = projectionString(payload, 'shift_id');
    final record = _ensureShift(shiftId, event);
    final existing = record._openedHlc;
    if (existing != null && event.hlc.compareTo(existing) >= 0) {
      return;
    }
    record._operatorId = projectionString(payload, 'operator_id');
    record._openingCash = projectionNumber(payload, 'opening_cash');
    record._openedAt = event.occurredAt;
    record._openedEventId = event.eventId;
    record._openedHlc = event.hlc;
  }

  void _applyClosed(DomainEvent event) {
    final payload = event.payload;
    final shiftId = projectionString(payload, 'shift_id');
    final record = _ensureShift(shiftId, event);
    if (record._closedHlc != null) {
      return;
    }
    record._closed = true;
    record._closedAt = event.occurredAt;
    record._closingCash = projectionNumber(payload, 'closing_cash');
    record._reportedExpectedCash = projectionNumber(payload, 'expected_cash');
    record._reportedVariance = projectionNumber(payload, 'variance');
    record._closedEventId = event.eventId;
    record._closedHlc = event.hlc;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'shifts': <Object?>[for (final record in _shifts.values) record.toJson()],
  };

  factory ShiftProjection.fromJson(Map<String, Object?> json) {
    final projection = ShiftProjection();
    final shiftsJson = json['shifts'];
    if (shiftsJson is List) {
      for (final raw in shiftsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = ShiftRecord.fromJson(Map<String, Object?>.from(raw));
        projection._shifts[record.shiftId] = record;
      }
    }
    return projection;
  }
}
