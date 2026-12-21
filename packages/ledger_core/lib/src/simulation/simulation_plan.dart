import 'dart:math' as math;

import 'deterministic_random.dart';
import 'network.dart';
import 'virtual_clock.dart';

/// 一条计划中的业务/同步动作。
class PlannedAction {
  const PlannedAction({
    required this.sequence,
    required this.timeMs,
    required this.deviceId,
    required this.kind,
    required this.params,
  });

  factory PlannedAction.fromJson(Map<String, Object?> json) {
    final rawParams = json['params'];
    if (rawParams is! Map) {
      throw const FormatException('action params must be a map');
    }
    return PlannedAction(
      sequence: _requireInt(json, 'sequence'),
      timeMs: _requireInt(json, 'time_ms'),
      deviceId: _requireString(json, 'device_id'),
      kind: SimulationActionKind.parse(_requireString(json, 'kind')),
      params: Map<String, Object?>.from(rawParams),
    );
  }

  final int sequence;
  final int timeMs;
  final String deviceId;
  final SimulationActionKind kind;
  final Map<String, Object?> params;

  Map<String, Object?> toJson() => <String, Object?>{
    'sequence': sequence,
    'time_ms': timeMs,
    'device_id': deviceId,
    'kind': kind.wireName,
    'params': params,
  };
}

/// 计划动作类型。
enum SimulationActionKind {
  shiftOpen('shift_open'),
  shiftClose('shift_close'),
  productCreated('product_created'),
  productUpdated('product_updated'),
  priceChanged('price_changed'),
  sale('sale'),
  returnSale('return_sale'),
  stockMove('stock_move'),
  sync('sync'),
  manualImport('manual_import');

  const SimulationActionKind(this.wireName);

  final String wireName;

  static SimulationActionKind parse(String value) {
    for (final kind in values) {
      if (kind.wireName == value) {
        return kind;
      }
    }
    throw FormatException('unknown action kind: $value');
  }

  /// 该动作产生的领域事件类型；非事件动作为 null。
  String? get eventType => switch (this) {
    SimulationActionKind.shiftOpen => 'shift.opened',
    SimulationActionKind.shiftClose => 'shift.closed',
    SimulationActionKind.productCreated => 'product.created',
    SimulationActionKind.productUpdated => 'product.updated',
    SimulationActionKind.priceChanged => 'price.changed',
    SimulationActionKind.sale => 'sale.committed',
    SimulationActionKind.returnSale => 'return.committed',
    SimulationActionKind.stockMove => 'stock.moved',
    SimulationActionKind.sync || SimulationActionKind.manualImport => null,
  };
}

/// 计划中的故障类型。
enum PlannedFaultKind {
  partition('partition'),
  isolation('isolation'),
  crash('crash');

  const PlannedFaultKind(this.wireName);

  final String wireName;

  static PlannedFaultKind parse(String value) {
    for (final kind in values) {
      if (kind.wireName == value) {
        return kind;
      }
    }
    throw FormatException('unknown fault kind: $value');
  }
}

/// 计划中的故障窗口。
class PlannedFault {
  const PlannedFault({
    required this.sequence,
    required this.kind,
    required this.devices,
    required this.startMs,
    required this.endMs,
  });

  factory PlannedFault.fromJson(Map<String, Object?> json) {
    final rawDevices = json['devices'];
    if (rawDevices is! List || !rawDevices.every((item) => item is String)) {
      throw const FormatException('fault devices must be a list of strings');
    }
    return PlannedFault(
      sequence: _requireInt(json, 'sequence'),
      kind: PlannedFaultKind.parse(_requireString(json, 'kind')),
      devices: rawDevices.cast<String>(),
      startMs: _requireInt(json, 'start_ms'),
      endMs: _requireInt(json, 'end_ms'),
    );
  }

  final int sequence;
  final PlannedFaultKind kind;
  final List<String> devices;
  final int startMs;
  final int endMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'sequence': sequence,
    'kind': kind.wireName,
    'devices': devices,
    'start_ms': startMs,
    'end_ms': endMs,
  };
}

/// 一次模拟运行的完整计划：设备、网络参数、动作与故障均可序列化复现。
class SimulationPlan {
  const SimulationPlan({
    required this.seed,
    required this.storeId,
    required this.deviceIds,
    required this.durationMs,
    required this.network,
    required this.actions,
    required this.faults,
  });

  factory SimulationPlan.fromJson(Map<String, Object?> json) {
    final rawDeviceIds = json['device_ids'];
    if (rawDeviceIds is! List ||
        !rawDeviceIds.every((item) => item is String)) {
      throw const FormatException('device_ids must be a list of strings');
    }
    final rawNetwork = json['network'];
    if (rawNetwork is! Map) {
      throw const FormatException('network must be a map');
    }
    final rawActions = json['actions'];
    if (rawActions is! List) {
      throw const FormatException('actions must be a list');
    }
    final rawFaults = json['faults'];
    if (rawFaults is! List) {
      throw const FormatException('faults must be a list');
    }
    return SimulationPlan(
      seed: _requireInt(json, 'seed'),
      storeId: _requireString(json, 'store_id'),
      deviceIds: rawDeviceIds.cast<String>(),
      durationMs: _requireInt(json, 'duration_ms'),
      network: NetworkProfile.fromJson(Map<String, Object?>.from(rawNetwork)),
      actions: rawActions
          .map(
            (item) =>
                PlannedAction.fromJson(Map<String, Object?>.from(item! as Map)),
          )
          .toList(growable: false),
      faults: rawFaults
          .map(
            (item) =>
                PlannedFault.fromJson(Map<String, Object?>.from(item! as Map)),
          )
          .toList(growable: false),
    );
  }

  final int seed;
  final String storeId;
  final List<String> deviceIds;
  final int durationMs;
  final NetworkProfile network;
  final List<PlannedAction> actions;
  final List<PlannedFault> faults;

  SimulationPlan copyWith({
    List<PlannedAction>? actions,
    List<PlannedFault>? faults,
    int? durationMs,
  }) {
    return SimulationPlan(
      seed: seed,
      storeId: storeId,
      deviceIds: deviceIds,
      durationMs: durationMs ?? this.durationMs,
      network: network,
      actions: actions ?? this.actions,
      faults: faults ?? this.faults,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'store_id': storeId,
    'device_ids': deviceIds,
    'duration_ms': durationMs,
    'network': network.toJson(),
    'actions': actions.map((action) => action.toJson()).toList(growable: false),
    'faults': faults.map((fault) => fault.toJson()).toList(growable: false),
  };
}

/// 从 seed 生成确定性模拟计划。
abstract final class SimulationPlanGenerator {
  static SimulationPlan generate({
    required int seed,
    int? deviceCount,
    int? durationMs,
  }) {
    final random = DeterministicRandom(mixSeed(seed, 0x51A1));
    final count = deviceCount ?? 2 + random.nextInt(4);
    if (count < 2 || count > 5) {
      throw ArgumentError.value(
        deviceCount,
        'deviceCount',
        'must be between 2 and 5',
      );
    }
    final resolvedDuration = durationMs ?? 20000 + random.nextInt(20001);
    if (resolvedDuration < 1000) {
      throw ArgumentError.value(
        durationMs,
        'durationMs',
        'must be at least 1000',
      );
    }
    final deviceIds = <String>[
      for (var index = 0; index < count; index++)
        'device-${(index + 1).toString().padLeft(2, '0')}',
    ];
    final network = NetworkProfile(
      baseLatencyMs: 2 + random.nextInt(28),
      jitterMs: 1 + random.nextInt(10),
      lossProbability: random.nextInt(11) / 100,
      duplicationProbability: random.nextInt(11) / 100,
    );

    final actions = <PlannedAction>[];
    var actionSequence = 0;
    void addAction(
      int timeMs,
      String deviceId,
      SimulationActionKind kind,
      Map<String, Object?> params,
    ) {
      actions.add(
        PlannedAction(
          sequence: actionSequence++,
          timeMs: timeMs.clamp(0, resolvedDuration),
          deviceId: deviceId,
          kind: kind,
          params: params,
        ),
      );
    }

    for (var deviceIndex = 0; deviceIndex < count; deviceIndex++) {
      final deviceId = deviceIds[deviceIndex];
      for (var productIndex = 0; productIndex < 2; productIndex++) {
        addAction(
          10 + deviceIndex,
          deviceId,
          SimulationActionKind.productCreated,
          <String, Object?>{
            'product_id': 'product-$deviceIndex-$productIndex',
            'sku': 'SKU-$deviceIndex-$productIndex',
            'name': '模拟商品 $deviceIndex-$productIndex',
            'category': 'sim',
            'unit': '件',
            'initial_price': 500 + random.nextInt(9501),
          },
        );
      }
      addAction(
        25 + deviceIndex,
        deviceId,
        SimulationActionKind.shiftOpen,
        <String, Object?>{
          'shift_id': 'shift-$deviceIndex-1',
          'operator_id': 'operator-$deviceIndex',
          'opening_cash': 10000 + random.nextInt(90001),
        },
      );
    }

    final operationCount = math.max(6, math.min(60, resolvedDuration ~/ 1000));
    for (var deviceIndex = 0; deviceIndex < count; deviceIndex++) {
      final deviceId = deviceIds[deviceIndex];
      final saleIds = <String>[];
      for (var opIndex = 0; opIndex < operationCount; opIndex++) {
        final baseTime =
            500 +
            ((resolvedDuration - 1000) * (opIndex + 1)) ~/ (operationCount + 1);
        final timeMs = (baseTime + random.rangeInclusive(-150, 150)).clamp(
          100,
          resolvedDuration - 100,
        );
        final roll = random.nextInt(100);
        if (roll < 55) {
          final saleId = 'sale-$deviceIndex-$opIndex';
          saleIds.add(saleId);
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.sale,
            _salePayload(random, deviceIndex, opIndex, saleId),
          );
        } else if (roll < 68) {
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.stockMove,
            _stockMovePayload(random, deviceIndex, opIndex),
          );
        } else if (roll < 78 && saleIds.isNotEmpty) {
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.returnSale,
            _returnPayload(random, deviceIndex, opIndex, random.pick(saleIds)),
          );
        } else if (roll < 87) {
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.priceChanged,
            _priceChangePayload(random, deviceIndex, opIndex, timeMs),
          );
        } else if (roll < 93) {
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.productUpdated,
            _productUpdatePayload(random, deviceIndex, opIndex),
          );
        } else {
          final saleId = 'sale-$deviceIndex-$opIndex';
          saleIds.add(saleId);
          addAction(
            timeMs,
            deviceId,
            SimulationActionKind.sale,
            _salePayload(random, deviceIndex, opIndex, saleId),
          );
        }
      }
      addAction(
        resolvedDuration - 50 + deviceIndex,
        deviceId,
        SimulationActionKind.shiftClose,
        <String, Object?>{
          'shift_id': 'shift-$deviceIndex-1',
          'closing_cash': 20000 + random.nextInt(80001),
          'expected_cash': 15000 + random.nextInt(80001),
          'variance': random.rangeInclusive(-500, 500),
        },
      );
    }

    final syncInterval = math.max(1500, resolvedDuration ~/ 40);
    for (var deviceIndex = 0; deviceIndex < count; deviceIndex++) {
      var timeMs = syncInterval + random.nextInt(500);
      while (timeMs < resolvedDuration - 100) {
        final peerIndex = _pickOtherIndex(random, count, deviceIndex);
        addAction(
          timeMs,
          deviceIds[deviceIndex],
          SimulationActionKind.sync,
          <String, Object?>{'peer': deviceIds[peerIndex]},
        );
        timeMs += syncInterval + random.rangeInclusive(-300, 300);
      }
    }

    final manualCount = 1 + random.nextInt(2);
    for (var manualIndex = 0; manualIndex < manualCount; manualIndex++) {
      final sourceIndex = random.nextInt(count);
      final targetIndex = _pickOtherIndex(random, count, sourceIndex);
      final timeMs =
          resolvedDuration ~/ 4 +
          random.nextInt(math.max(1, resolvedDuration ~/ 3));
      addAction(
        timeMs,
        deviceIds[targetIndex],
        SimulationActionKind.manualImport,
        <String, Object?>{
          'source': deviceIds[sourceIndex],
          'bundle_id': 'bundle-$manualIndex',
          'duplicate': manualIndex == 0 ? true : random.chance(0.5),
        },
      );
    }

    final faults = <PlannedFault>[];
    var faultSequence = 0;
    final partitionCount = 1 + random.nextInt(3);
    for (var index = 0; index < partitionCount; index++) {
      final startMs = (resolvedDuration * (10 + random.nextInt(55)) / 100)
          .round();
      final lengthMs = math.max(
        500,
        (resolvedDuration * (5 + random.nextInt(15)) / 100).round(),
      );
      if (random.chance(0.35)) {
        faults.add(
          PlannedFault(
            sequence: faultSequence++,
            kind: PlannedFaultKind.isolation,
            devices: <String>[deviceIds[random.nextInt(count)]],
            startMs: startMs,
            endMs: startMs + lengthMs,
          ),
        );
      } else {
        final leftIndex = random.nextInt(count);
        final rightIndex = _pickOtherIndex(random, count, leftIndex);
        faults.add(
          PlannedFault(
            sequence: faultSequence++,
            kind: PlannedFaultKind.partition,
            devices: <String>[deviceIds[leftIndex], deviceIds[rightIndex]],
            startMs: startMs,
            endMs: startMs + lengthMs,
          ),
        );
      }
    }
    for (var deviceIndex = 0; deviceIndex < count; deviceIndex++) {
      if (!random.chance(0.45)) {
        continue;
      }
      final startMs = (resolvedDuration * (25 + random.nextInt(40)) / 100)
          .round();
      final lengthMs = 500 + random.nextInt(2500);
      faults.add(
        PlannedFault(
          sequence: faultSequence++,
          kind: PlannedFaultKind.crash,
          devices: <String>[deviceIds[deviceIndex]],
          startMs: startMs,
          endMs: startMs + lengthMs,
        ),
      );
    }

    actions.sort((left, right) {
      final timeOrder = left.timeMs.compareTo(right.timeMs);
      if (timeOrder != 0) {
        return timeOrder;
      }
      return left.sequence.compareTo(right.sequence);
    });
    faults.sort((left, right) => left.sequence.compareTo(right.sequence));

    return SimulationPlan(
      seed: seed,
      storeId: 'store-simulation',
      deviceIds: deviceIds,
      durationMs: resolvedDuration,
      network: network,
      actions: actions,
      faults: faults,
    );
  }
}

int _pickOtherIndex(DeterministicRandom random, int count, int excludedIndex) {
  final index = random.nextInt(count - 1);
  return index >= excludedIndex ? index + 1 : index;
}

Map<String, Object?> _salePayload(
  DeterministicRandom random,
  int deviceIndex,
  int opIndex,
  String saleId,
) {
  final quantity = 1 + random.nextInt(3);
  final unitPrice = 500 + random.nextInt(9501);
  final discount = random.nextInt(200);
  final total = quantity * unitPrice - discount;
  final paymentMethod = <String>['cash', 'wechat', 'alipay'][random.nextInt(3)];
  return <String, Object?>{
    'sale_id': saleId,
    'lines': <Map<String, Object?>>[
      <String, Object?>{
        'product_id': 'product-$deviceIndex-0',
        'sku': 'SKU-$deviceIndex-0',
        'name': '模拟商品 $deviceIndex-0',
        'qty': quantity,
        'unit_price': unitPrice,
        'discount': discount,
      },
    ],
    'payments': <Map<String, Object?>>[
      <String, Object?>{'method': paymentMethod, 'amount': total},
    ],
    'total': total,
    'operator_id': 'operator-$deviceIndex',
    'shift_id': 'shift-$deviceIndex-1',
  };
}

Map<String, Object?> _returnPayload(
  DeterministicRandom random,
  int deviceIndex,
  int opIndex,
  String originalSaleId,
) {
  final quantity = 1 + random.nextInt(2);
  final unitPrice = 500 + random.nextInt(9501);
  return <String, Object?>{
    'return_id': 'return-$deviceIndex-$opIndex',
    'original_sale_id': originalSaleId,
    'lines': <Map<String, Object?>>[
      <String, Object?>{
        'product_id': 'product-$deviceIndex-0',
        'sku': 'SKU-$deviceIndex-0',
        'name': '模拟商品 $deviceIndex-0',
        'qty': quantity,
        'unit_price': unitPrice,
        'discount': 0,
      },
    ],
    'refund_method': 'cash',
    'operator_id': 'operator-$deviceIndex',
  };
}

Map<String, Object?> _stockMovePayload(
  DeterministicRandom random,
  int deviceIndex,
  int opIndex,
) {
  final direction = <String>['in', 'out', 'adjust'][random.nextInt(3)];
  return <String, Object?>{
    'movement_id': 'movement-$deviceIndex-$opIndex',
    'stock_unit_id': 'stock-unit-$deviceIndex-1',
    'direction': direction,
    'qty': 1 + random.nextInt(20),
    'reason': direction == 'in' ? 'purchase' : 'simulation',
    'reference': 'ref-$deviceIndex-$opIndex',
  };
}

Map<String, Object?> _priceChangePayload(
  DeterministicRandom random,
  int deviceIndex,
  int opIndex,
  int timeMs,
) {
  final oldPrice = 500 + random.nextInt(9501);
  return <String, Object?>{
    'product_id': 'product-$deviceIndex-0',
    'old_price': oldPrice,
    'new_price': oldPrice + random.rangeInclusive(-200, 500),
    'effective_at': defaultSimulationEpoch
        .add(Duration(milliseconds: timeMs))
        .toIso8601String(),
    'operator_id': 'operator-$deviceIndex',
  };
}

Map<String, Object?> _productUpdatePayload(
  DeterministicRandom random,
  int deviceIndex,
  int opIndex,
) {
  return <String, Object?>{
    'product_id': 'product-$deviceIndex-1',
    'changed_fields': <String>['name'],
    'old_values': <String, Object?>{
      'name': '模拟商品 $deviceIndex-1',
      'revision': opIndex,
    },
  };
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$key must be a non-empty string');
  }
  return value;
}

int _requireInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('$key must be an integer');
  }
  return value;
}
