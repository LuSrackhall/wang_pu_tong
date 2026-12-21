import 'dart:convert';
import 'dart:math' as math;

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

/// 一个可复现的跨设备事件全集。
///
/// 同一个 seed 在任何平台都会生成完全相同的事件，便于属性失败后按 seed
/// 复现；属性测试可以把 [events] 任意切分、洗牌或重复叠加以验证并集性质。
final class GeneratedEventSet {
  const GeneratedEventSet({required this.seed, required this.events});

  final int seed;
  final List<LedgerEvent> events;
}

final DateTime _generationEpoch = DateTime.utc(2026, 3, 1, 7);

String _eventId(int seed, int ordinal) {
  final value = (seed * 1000003 + ordinal) & 0xFFFFFFFFFFFF;
  final hex = value.toRadixString(16).padLeft(12, '0');
  return '01930000-0000-7000-8000-$hex';
}

/// 生成确定性的多设备事件场景，覆盖商品、价格、库存、收银、退货、冲正与班次。
GeneratedEventSet generateEventSet(int seed) {
  final random = DeterministicRandom(mixSeed(seed, 0x50524F50));
  final deviceCount = 2 + random.nextInt(3);
  final events = <LedgerEvent>[];
  var ordinal = 0;

  String nextEventId() => _eventId(seed, ++ordinal);

  for (var deviceIndex = 0; deviceIndex < deviceCount; deviceIndex++) {
    final deviceId = 'device-${deviceIndex + 1}';
    var seq = 0;
    var at = _generationEpoch.add(Duration(minutes: deviceIndex));

    LedgerEvent add(String type, Map<String, Object?> payload) {
      seq++;
      at = at.add(Duration(minutes: 1 + random.nextInt(4)));
      final event = LedgerEvent.create(
        eventId: nextEventId(),
        storeId: 'store-property',
        deviceId: deviceId,
        seq: seq,
        type: type,
        payload: payload,
        hlc: Hlc(
          physical: at.millisecondsSinceEpoch,
          logical: seq,
          deviceId: deviceId,
        ),
        occurredAt: at,
        receivedAt: at,
      );
      events.add(event);
      return event;
    }

    final productIds = <String>[];
    final productPrices = <String, num>{};
    final productCount = 1 + random.nextInt(3);
    for (var productIndex = 0; productIndex < productCount; productIndex++) {
      final productId = 'prod-$deviceIndex-$productIndex';
      final initialPrice = 100 + random.nextInt(1901);
      add('product.created', <String, Object?>{
        'product_id': productId,
        'sku': 'SKU-$deviceIndex-$productIndex',
        'name': '属性商品 $deviceIndex-$productIndex',
        'category': 'property',
        'unit': '件',
        'initial_price': initialPrice,
      });
      productIds.add(productId);
      productPrices[productId] = initialPrice;
    }

    final shiftId = 'shift-$deviceIndex';
    add('shift.opened', <String, Object?>{
      'shift_id': shiftId,
      'operator_id': 'op-$deviceIndex',
      'opening_cash': 10000 + random.nextInt(90001),
    });

    final saleIds = <String>[];
    final operationCount = 10 + random.nextInt(11);
    for (var opIndex = 0; opIndex < operationCount; opIndex++) {
      final roll = random.nextInt(100);
      if (roll < 50) {
        final saleId = 'sale-$deviceIndex-$opIndex';
        final lineCount = 1 + random.nextInt(2);
        final lines = <Map<String, Object?>>[];
        var total = 0;
        for (var lineIndex = 0; lineIndex < lineCount; lineIndex++) {
          final productId = random.pick(productIds);
          final qty = 1 + random.nextInt(3);
          final unitPrice = 100 + random.nextInt(1901);
          final discount = random.nextInt(50);
          total += qty * unitPrice - discount;
          lines.add(<String, Object?>{
            'product_id': productId,
            'sku': 'SKU-$productId',
            'name': '属性商品 $productId',
            'qty': qty,
            'unit_price': unitPrice,
            'discount': discount,
          });
        }
        final method = random.pick(<String>[
          'cash',
          'wechat',
          'card',
          'alipay',
        ]);
        add('sale.committed', <String, Object?>{
          'sale_id': saleId,
          'lines': lines,
          'payments': <Map<String, Object?>>[
            <String, Object?>{'method': method, 'amount': total},
          ],
          'total': total,
          'operator_id': 'op-$deviceIndex',
          'shift_id': shiftId,
        });
        saleIds.add(saleId);
      } else if (roll < 70) {
        final direction = random.pick(<String>['in', 'out', 'adjust']);
        add('stock.moved', <String, Object?>{
          'movement_id': 'move-$deviceIndex-$opIndex',
          'stock_unit_id': random.pick(productIds),
          'direction': direction,
          'qty': 1 + random.nextInt(20),
          'reason': 'property',
          'reference': 'ref-$deviceIndex-$opIndex',
        });
      } else if (roll < 80 && saleIds.isNotEmpty) {
        final originalSaleId = random.pick(saleIds);
        final productId = random.pick(productIds);
        final qty = 1 + random.nextInt(2);
        final unitPrice = 100 + random.nextInt(1901);
        add('return.committed', <String, Object?>{
          'return_id': 'return-$deviceIndex-$opIndex',
          'original_sale_id': originalSaleId,
          'lines': <Map<String, Object?>>[
            <String, Object?>{
              'product_id': productId,
              'sku': 'SKU-$productId',
              'name': '属性商品 $productId',
              'qty': qty,
              'unit_price': unitPrice,
              'discount': 0,
            },
          ],
          'refund_method': random.pick(<String>['cash', 'wechat']),
          'operator_id': 'op-$deviceIndex',
        });
      } else if (roll < 90) {
        final productId = random.pick(productIds);
        final oldPrice = productPrices[productId] ?? 100;
        final newPrice = oldPrice + random.rangeInclusive(-50, 200);
        add('price.changed', <String, Object?>{
          'product_id': productId,
          'old_price': oldPrice,
          'new_price': newPrice,
          'effective_at': at.toIso8601String(),
          'operator_id': 'op-$deviceIndex',
        });
        productPrices[productId] = newPrice;
      } else {
        final productId = random.pick(productIds);
        add('product.updated', <String, Object?>{
          'product_id': productId,
          'changed_fields': <Object?>['name'],
          'old_values': <String, Object?>{'name': '属性商品 $productId'},
          'new_values': <String, Object?>{'name': '属性商品-$opIndex'},
        });
      }
    }

    if (random.chance(0.5) && saleIds.isNotEmpty) {
      add('sale.voided', <String, Object?>{
        'sale_id': random.pick(saleIds),
        'reason': 'property',
        'operator_id': 'op-$deviceIndex',
      });
    }

    add('shift.closed', <String, Object?>{
      'shift_id': shiftId,
      'closing_cash': 20000 + random.nextInt(80001),
      'expected_cash': 15000 + random.nextInt(80001),
      'variance': random.rangeInclusive(-500, 500),
    });
  }

  return GeneratedEventSet(
    seed: seed,
    events: List<LedgerEvent>.unmodifiable(events),
  );
}

/// 把事件全集按 seed 确定性切分成 [partCount] 份。
List<List<LedgerEvent>> splitEventSet(
  List<LedgerEvent> events,
  int partCount,
  int seed,
) {
  final random = DeterministicRandom(mixSeed(seed, 0x53504C54));
  final parts = <List<LedgerEvent>>[
    for (var index = 0; index < partCount; index++) <LedgerEvent>[],
  ];
  for (final event in events) {
    parts[random.nextInt(partCount)].add(event);
  }
  return parts;
}

/// 按给定顺序把多组事件合并进一个内存账本（并集语义）。
SimulatedLedger mergeEventGroups(Iterable<Iterable<LedgerEvent>> groups) {
  final ledger = SimulatedLedger();
  for (final group in groups) {
    ledger.appendAll(group);
  }
  return ledger;
}

/// 按 seed 确定性洗牌。
List<LedgerEvent> shuffledEvents(List<LedgerEvent> events, int seed) {
  final random = DeterministicRandom(seed);
  final result = List<LedgerEvent>.of(events);
  for (var index = result.length - 1; index > 0; index--) {
    final swapIndex = random.nextInt(index + 1);
    final value = result[index];
    result[index] = result[swapIndex];
    result[swapIndex] = value;
  }
  return result;
}

/// 投影快照内容哈希，作为整份投影状态的稳定指纹。
String projectionFingerprint(Iterable<LedgerEvent> events) {
  return LedgerProjection.rebuild(events).snapshot().contentHash;
}

/// 对生成的失败事件集做贪心最小化：反复尝试删块，直到无法再缩小。
///
/// 返回的集合保证任意单条事件移除后属性不再失败（1-minimal），用于在属性
/// 失败时输出可直接定位的最小事件集。
List<LedgerEvent> minimizeFailingEvents(
  List<LedgerEvent> events,
  bool Function(List<LedgerEvent> candidate) stillFails,
) {
  var current = List<LedgerEvent>.of(events);
  var chunk = math.max(1, current.length ~/ 2);
  while (chunk >= 1) {
    var index = 0;
    while (index < current.length) {
      final end = math.min(index + chunk, current.length);
      final candidate = List<LedgerEvent>.of(current)..removeRange(index, end);
      if (candidate.isNotEmpty && stillFails(candidate)) {
        current = candidate;
      } else {
        index = end;
      }
    }
    if (chunk == 1) {
      break;
    }
    chunk = math.max(1, chunk ~/ 2);
  }
  return current;
}

/// 把最小失败事件集格式化为可复制的 JSON 行，便于按事件内容定位问题。
String describeMinimalEventSet(List<LedgerEvent> events) {
  final buffer = StringBuffer('最小失败事件集（${events.length} 条）：');
  for (final event in events) {
    buffer.write('\n  ${jsonEncode(event.toJson())}');
  }
  return buffer.toString();
}

typedef SeedProperty = void Function(int seed, GeneratedEventSet scenario);

/// 按 seed 1..[iterations] 运行属性；首次失败时最小化事件集并抛出带
/// seed 与最小事件集的 [TestFailure]。
void expectPropertyHolds({
  required String description,
  required int iterations,
  required SeedProperty body,
}) {
  for (var seed = 1; seed <= iterations; seed++) {
    final scenario = generateEventSet(seed);
    var failureDetail = '';
    bool fails(List<LedgerEvent> candidateEvents) {
      try {
        body(seed, GeneratedEventSet(seed: seed, events: candidateEvents));
        return false;
      } catch (error) {
        failureDetail = '$error';
        return true;
      }
    }

    if (!fails(scenario.events)) {
      continue;
    }
    final minimal = minimizeFailingEvents(scenario.events, fails);
    throw TestFailure(
      '属性失败：$description\nseed=$seed\n$failureDetail\n'
      '${describeMinimalEventSet(minimal)}',
    );
  }
}
