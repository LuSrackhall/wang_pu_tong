import 'dart:math';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

/// WP-2 投影单测共享事件构造器与收敛断言辅助。
const int wpt2BasePhysical = 1775000000000;

int wpt2Cmp(DomainEvent a, DomainEvent b) {
  final order = a.hlc.compareTo(b.hlc);
  return order != 0 ? order : a.eventId.compareTo(b.eventId);
}

LedgerEvent wpt2Event(
  String type,
  Map<String, Object?> payload, {
  required int physical,
  required int seq,
  String deviceId = 'device-a',
  String? eventId,
  int logical = 0,
}) {
  final occurredAt = DateTime.fromMillisecondsSinceEpoch(physical, isUtc: true);
  return LedgerEvent.create(
    eventId: eventId ?? _wpt2EventId(physical, seq, deviceId),
    storeId: 'store-1',
    deviceId: deviceId,
    seq: seq,
    type: type,
    payload: payload,
    hlc: Hlc(physical: physical, logical: logical, deviceId: deviceId),
    occurredAt: occurredAt,
    receivedAt: occurredAt,
  );
}

Map<String, Object?> wpt2Created({
  required String stockUnitId,
  String productId = 'p-1',
  String barcode = '6900000000001',
  String unit = '瓶',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'name': '测试商品',
  'category': '测试分类',
  'barcode': barcode,
  'unit': unit,
  'price_cents': 350,
  'operator_id': 'op-1',
};

Map<String, Object?> wpt2Moved({
  required String movementId,
  required String stockUnitId,
  required String direction,
  required num qty,
}) => <String, Object?>{
  'movement_id': movementId,
  'stock_unit_id': stockUnitId,
  'direction': direction,
  'qty': qty,
  'reason': 'test',
  'reference': 'ref-$movementId',
};

Map<String, Object?> wpt2PairCreated({
  required String pairId,
  required String sourceStockUnitId,
  required String targetStockUnitId,
}) => <String, Object?>{
  'pair_id': pairId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'operator_id': 'op-1',
};

Map<String, Object?> wpt2PairRemoved(String pairId) => <String, Object?>{
  'pair_id': pairId,
  'reason': '取消配对',
};

Map<String, Object?> wpt2Unpacked({
  required String unpackId,
  required String sourceStockUnitId,
  required String targetStockUnitId,
  required int actualQty,
  String note = '',
}) => <String, Object?>{
  'unpack_id': unpackId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'actual_qty': actualQty,
  'operator_id': 'op-1',
  'note': note,
};

/// 同一事件集合经 rebuild / applyAll / catchUp 与 HLC 升序基准四入口收敛一致。
void wpt2ExpectConverged(List<LedgerEvent> events) {
  final sorted = <LedgerEvent>[...events]..sort(wpt2Cmp);
  final baseline = LedgerProjection.rebuild(sorted);

  final permutations = <List<LedgerEvent>>[
    events,
    <LedgerEvent>[...events].reversed.toList(),
    for (final seed in <int>[1, 7, 42])
      List<LedgerEvent>.of(events)..shuffle(Random(seed)),
  ];

  for (final order in permutations) {
    final entries = <LedgerProjection>[
      LedgerProjection.rebuild(order),
      LedgerProjection()..applyAll(order),
      LedgerProjection()..catchUp(order),
    ];
    for (final projection in entries) {
      expect(projection.inventory.stockLevels, baseline.inventory.stockLevels);
      expect(
        projection.inventory.conflicts
            .map((conflict) => conflict.eventId)
            .toList(),
        baseline.inventory.conflicts
            .map((conflict) => conflict.eventId)
            .toList(),
      );
      expect(
        projection.stockUnits.allUnpacks
            .map((record) => record.eventId)
            .toSet(),
        baseline.stockUnits.allUnpacks.map((record) => record.eventId).toSet(),
      );
      expect(
        projection.stockUnits.allUnpacks.length,
        baseline.stockUnits.allUnpacks.length,
      );
      expect(
        (projection.inventory.toJson()['stock_unpacks'] as List).length,
        (baseline.inventory.toJson()['stock_unpacks'] as List).length,
      );
      expect(
        projection.stockUnits.conflictUnpackEventIds,
        baseline.stockUnits.conflictUnpackEventIds,
      );
    }
  }

  for (final stockUnitId in baseline.inventory.stockLevels.keys) {
    expect(
      baseline.inventory.stockFor(stockUnitId) >= 0,
      isTrue,
      reason: '源库存不得为负：$stockUnitId',
    );
  }
}

String _wpt2EventId(int physical, int seq, String deviceId) {
  final offset = (physical - wpt2BasePhysical) & 0xFFFF;
  final deviceVariant = deviceId == 'device-b' ? 0xA : 0x8;
  final value =
      (deviceVariant << 40) | ((seq & 0xFF) << 32) | (offset << 16) | 0x8;
  final tail = value.toRadixString(16).padLeft(12, '0');
  assert(tail.length == 12, 'UUIDv7 last segment must be 12 hex chars');
  return '01930000-0000-7000-8000-$tail';
}
