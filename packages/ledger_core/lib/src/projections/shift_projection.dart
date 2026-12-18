import '../event.dart';
import '../hlc.dart';
import '../money.dart';
import 'projection_support.dart';

/// 班次投影记录。
final class ShiftRecord {
  ShiftRecord._({
    required this.shiftId,
    required String operatorId,
    required Money openingCash,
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
  Money _openingCash;
  DateTime _openedAt;
  String _openedEventId;
  Hlc? _openedHlc;

  bool _closed = false;
  DateTime? _closedAt;
  Money? _closingCash;
  Money? _reportedExpectedCash;
  Money? _reportedVariance;
  String? _closedEventId;
  Hlc? _closedHlc;

  String get operatorId => _operatorId;
  Money get openingCash => _openingCash;
  DateTime get openedAt => _openedAt;
  String get openedEventId => _openedEventId;
  Hlc? get openedHlc => _openedHlc;
  bool get closed => _closed;
  DateTime? get closedAt => _closedAt;
  Money? get closingCash => _closingCash;
  Money? get reportedExpectedCash => _reportedExpectedCash;
  Money? get reportedVariance => _reportedVariance;
  String? get closedEventId => _closedEventId;

  Map<String, Object?> toJson() => <String, Object?>{
    'shift_id': shiftId,
    'operator_id': _operatorId,
    'opening_cash': _openingCash.toYuan(),
    'opening_cash_cents': _openingCash.cents,
    'opened_at': _openedAt.toUtc().toIso8601String(),
    'opened_event_id': _openedEventId,
    'opened_hlc': _openedHlc?.toJson(),
    'closed': _closed,
    'closed_at': _closedAt?.toUtc().toIso8601String(),
    'closing_cash': _closingCash?.toYuan(),
    'closing_cash_cents': _closingCash?.cents,
    'reported_expected_cash': _reportedExpectedCash?.toYuan(),
    'reported_expected_cash_cents': _reportedExpectedCash?.cents,
    'reported_variance': _reportedVariance?.toYuan(),
    'reported_variance_cents': _reportedVariance?.cents,
    'closed_event_id': _closedEventId,
    'closed_hlc': _closedHlc?.toJson(),
  };

  factory ShiftRecord.fromJson(Map<String, Object?> json) {
    final openedHlcJson = json['opened_hlc'];
    final closedHlcJson = json['closed_hlc'];
    final record = ShiftRecord._(
      shiftId: projectionString(json, 'shift_id'),
      operatorId: projectionString(json, 'operator_id'),
      openingCash: projectionMoney(json, 'opening_cash'),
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
    record._closingCash = projectionOptionalMoney(json, 'closing_cash');
    record._reportedExpectedCash = projectionOptionalMoney(
      json,
      'reported_expected_cash',
    );
    record._reportedVariance = projectionOptionalMoney(
      json,
      'reported_variance',
    );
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
        openingCash: Money.zero,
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
    record._openingCash = projectionMoney(payload, 'opening_cash');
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
    record._closingCash = projectionMoney(payload, 'closing_cash');
    record._reportedExpectedCash = projectionMoney(payload, 'expected_cash');
    record._reportedVariance = projectionMoney(payload, 'variance');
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
