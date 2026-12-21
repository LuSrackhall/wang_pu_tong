import '../event.dart';
import '../hlc.dart';
import 'projection_support.dart';

/// 进货单的一行：库存单位与数量。
final class PurchaseLine {
  const PurchaseLine({required this.stockUnitId, required this.qty});

  final String stockUnitId;
  final int qty;

  Map<String, Object?> toJson() => <String, Object?>{
    'stock_unit_id': stockUnitId,
    'qty': qty,
  };

  factory PurchaseLine.fromJson(Map<String, Object?> json) {
    final rawQty = json['qty'];
    if (rawQty is! num) {
      throw const FormatException('purchase line qty must be a number');
    }
    return PurchaseLine(
      stockUnitId: projectionString(json, 'stock_unit_id'),
      qty: rawQty.toInt(),
    );
  }
}

/// 进货单投影记录：一条 `purchase.received` 事件。
///
/// 只记实付总额 `totalPaidCents`（可选，缺省 null），不设任何单价格 /
/// 成本字段。
final class PurchaseRecord {
  const PurchaseRecord({
    required this.purchaseId,
    required this.lines,
    required this.totalPaidCents,
    required this.note,
    required this.operatorId,
    required this.authorizedBy,
    required this.occurredAt,
    required this.eventId,
    required this.hlc,
  });

  final String purchaseId;
  final List<PurchaseLine> lines;
  final int? totalPaidCents;
  final String note;
  final String operatorId;
  final String authorizedBy;
  final DateTime occurredAt;
  final String eventId;
  final Hlc hlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'purchase_id': purchaseId,
    'lines': <Object?>[for (final line in lines) line.toJson()],
    'total_paid_cents': totalPaidCents,
    'note': note,
    'operator_id': operatorId,
    'authorized_by': authorizedBy,
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    'event_id': eventId,
    'hlc': hlc.toJson(),
  };

  factory PurchaseRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('purchase hlc must be a map');
    }
    final rawLines = json['lines'];
    final lines = <PurchaseLine>[];
    if (rawLines is List) {
      for (final raw in rawLines) {
        if (raw is Map) {
          lines.add(PurchaseLine.fromJson(Map<String, Object?>.from(raw)));
        }
      }
    }
    final rawTotal = json['total_paid_cents'];
    return PurchaseRecord(
      purchaseId: projectionString(json, 'purchase_id'),
      lines: List<PurchaseLine>.unmodifiable(lines),
      totalPaidCents: rawTotal is num ? rawTotal.toInt() : null,
      note: projectionString(json, 'note'),
      operatorId: projectionString(json, 'operator_id'),
      authorizedBy: projectionString(json, 'authorized_by'),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
    );
  }
}

/// 进货单投影：按 `purchase.received` 事件记录进货单。
final class PurchaseProjection {
  PurchaseProjection();

  final Map<String, PurchaseRecord> _purchases = <String, PurchaseRecord>{};

  Map<String, PurchaseRecord> get purchases =>
      Map<String, PurchaseRecord>.unmodifiable(_purchases);

  List<PurchaseRecord> get allPurchases =>
      List<PurchaseRecord>.unmodifiable(_purchases.values);

  PurchaseRecord? purchase(String purchaseId) => _purchases[purchaseId];

  /// 包含指定库存单位行的全部进货单。
  List<PurchaseRecord> purchasesForStockUnit(String stockUnitId) {
    final matches = _purchases.values
        .where(
          (PurchaseRecord record) => record.lines.any(
            (PurchaseLine line) => line.stockUnitId == stockUnitId,
          ),
        )
        .toList(growable: false);
    return List<PurchaseRecord>.unmodifiable(matches);
  }

  /// 全部进货单的实付总额累计（无 total_paid_cents 的进货单按 0 计）。
  int get totalPaidCents {
    var total = 0;
    for (final record in _purchases.values) {
      total += record.totalPaidCents ?? 0;
    }
    return total;
  }

  void apply(DomainEvent event) {
    if (event.type == 'purchase.received') {
      _applyReceived(event);
    }
  }

  void _applyReceived(DomainEvent event) {
    final payload = event.payload;
    final purchaseId = projectionString(payload, 'purchase_id').trim();
    if (purchaseId.isEmpty) {
      throw const FormatException(
        'purchase.received purchase_id must not be empty',
      );
    }
    final rawLines = projectionMapList(payload, 'lines');
    if (rawLines.isEmpty) {
      throw const FormatException('purchase.received lines must not be empty');
    }
    final lines = <PurchaseLine>[];
    for (final rawLine in rawLines) {
      final stockUnitId = projectionString(rawLine, 'stock_unit_id').trim();
      if (stockUnitId.isEmpty) {
        throw const FormatException(
          'purchase.received stock_unit_id must not be empty',
        );
      }
      final rawQty = rawLine['qty'];
      if (rawQty is! int) {
        throw const FormatException(
          'purchase.received line qty must be an integer',
        );
      }
      if (rawQty <= 0) {
        throw const FormatException('purchase.received line qty must be > 0');
      }
      lines.add(PurchaseLine(stockUnitId: stockUnitId, qty: rawQty));
    }
    final rawTotal = payload['total_paid_cents'];
    if (rawTotal != null && (rawTotal is! int || rawTotal < 0)) {
      throw const FormatException(
        'purchase.received total_paid_cents must be a non-negative integer',
      );
    }
    final rawNote = payload['note'];
    _purchases[purchaseId] = PurchaseRecord(
      purchaseId: purchaseId,
      lines: List<PurchaseLine>.unmodifiable(lines),
      totalPaidCents: rawTotal as int?,
      note: rawNote is String ? rawNote.trim() : '',
      operatorId: projectionString(payload, 'operator_id'),
      authorizedBy: projectionString(payload, 'authorized_by'),
      occurredAt: event.occurredAt,
      eventId: event.eventId,
      hlc: event.hlc,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'purchases': <Object?>[
      for (final record in _purchases.values) record.toJson(),
    ],
  };

  factory PurchaseProjection.fromJson(Map<String, Object?> json) {
    final projection = PurchaseProjection();
    final raw = json['purchases'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final record = PurchaseRecord.fromJson(
            Map<String, Object?>.from(item),
          );
          projection._purchases[record.purchaseId] = record;
        }
      }
    }
    return projection;
  }
}
