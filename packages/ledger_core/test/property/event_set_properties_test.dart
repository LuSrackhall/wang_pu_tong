import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'property_support.dart';

const int _iterations = 30;

void main() {
  group('事件并集性质', () {
    test('交换律：merge(A, B) 与 merge(B, A) 事件集合与投影一致', () {
      expectPropertyHolds(
        description: '事件并集满足交换律',
        iterations: _iterations,
        body: (seed, scenario) {
          final parts = splitEventSet(scenario.events, 2, seed);
          final left = mergeEventGroups(<List<LedgerEvent>>[
            parts[0],
            parts[1],
          ]);
          final right = mergeEventGroups(<List<LedgerEvent>>[
            parts[1],
            parts[0],
          ]);

          expect(left.eventIds(), equals(right.eventIds()));
          expect(left.contentHash(), equals(right.contentHash()));
          expect(left.conflicts, isEmpty);
          expect(
            projectionFingerprint(left.allEvents()),
            equals(projectionFingerprint(right.allEvents())),
          );
        },
      );
    });

    test('结合律：merge(merge(A, B), C) 与 merge(A, merge(B, C)) 一致', () {
      expectPropertyHolds(
        description: '事件并集满足结合律',
        iterations: _iterations,
        body: (seed, scenario) {
          final parts = splitEventSet(scenario.events, 3, seed);
          final mergedLeft = mergeEventGroups(<List<LedgerEvent>>[
            parts[0],
            parts[1],
          ]);
          final mergedRight = mergeEventGroups(<List<LedgerEvent>>[
            parts[1],
            parts[2],
          ]);
          final left = mergeEventGroups(<List<LedgerEvent>>[
            mergedLeft.allEvents(),
            parts[2],
          ]);
          final right = mergeEventGroups(<List<LedgerEvent>>[
            parts[0],
            mergedRight.allEvents(),
          ]);

          expect(left.eventIds(), equals(right.eventIds()));
          expect(left.contentHash(), equals(right.contentHash()));
          expect(left.conflicts, isEmpty);
          expect(
            projectionFingerprint(left.allEvents()),
            equals(projectionFingerprint(right.allEvents())),
          );
        },
      );
    });

    test('幂等：merge(A, A) 与 A 事件集合与投影一致，重复事件不重复计账', () {
      expectPropertyHolds(
        description: '事件并集满足幂等律',
        iterations: _iterations,
        body: (seed, scenario) {
          final once = mergeEventGroups(<List<LedgerEvent>>[scenario.events]);
          final twice = mergeEventGroups(<List<LedgerEvent>>[
            scenario.events,
            scenario.events,
          ]);

          expect(twice.length, equals(once.length));
          expect(twice.eventIds(), equals(once.eventIds()));
          expect(twice.contentHash(), equals(once.contentHash()));
          expect(twice.conflicts, isEmpty);
          expect(
            projectionFingerprint(twice.allEvents()),
            equals(projectionFingerprint(once.allEvents())),
          );
          expect(
            projectionFingerprint(<LedgerEvent>[
              ...scenario.events,
              ...scenario.events,
            ]),
            equals(projectionFingerprint(scenario.events)),
          );
        },
      );
    });
  });

  group('重放确定性', () {
    test('任意顺序重放：投影快照与销售汇总完全一致', () {
      expectPropertyHolds(
        description: '任意顺序重放投影一致',
        iterations: _iterations,
        body: (seed, scenario) {
          final baseline = LedgerProjection.rebuild(scenario.events);
          final baselineHash = baseline.snapshot().contentHash;
          expect(
            baseline.appliedEventCount,
            equals(scenario.events.length),
            reason: '事件集中不应出现重复 event_id',
          );

          for (var variant = 0; variant < 5; variant++) {
            final shuffled = shuffledEvents(
              scenario.events,
              mixSeed(seed, 0x1000 + variant),
            );
            final projection = LedgerProjection.rebuild(shuffled);

            expect(
              projection.snapshot().contentHash,
              equals(baselineHash),
              reason: 'variant=$variant 顺序重放产生不同投影',
            );
            expect(
              projection.appliedEventCount,
              equals(baseline.appliedEventCount),
            );
            expect(projection.sales.grossSales, baseline.sales.grossSales);
            expect(projection.sales.returnsTotal, baseline.sales.returnsTotal);
            expect(projection.sales.voidsTotal, baseline.sales.voidsTotal);
          }
        },
      );
    });

    test('重复导入不重复计账：SimulatedDevice 二次导入插入为 0', () {
      for (var seed = 1; seed <= 20; seed++) {
        final scenario = generateEventSet(seed);
        final source = SimulatedDevice(
          deviceId: 'source',
          storeId: 'store-property',
          index: 0,
          clock: VirtualClock(),
        );
        expect(
          source.importEvents(scenario.events),
          equals(scenario.events.length),
          reason: 'seed=$seed 源设备首次导入应全部成功',
        );

        final target = SimulatedDevice(
          deviceId: 'target',
          storeId: 'store-property',
          index: 1,
          clock: VirtualClock(),
        );
        final exportBundle = source.exportEvents();
        final firstImport = target.importEvents(decodeEvents(exportBundle));
        final secondImport = target.importEvents(decodeEvents(exportBundle));

        expect(
          firstImport,
          equals(scenario.events.length),
          reason: 'seed=$seed 首次导入应全部成功',
        );
        expect(secondImport, equals(0), reason: 'seed=$seed 二次导入应为幂等空操作');
        expect(
          target.duplicateImportCount,
          equals(scenario.events.length),
          reason: 'seed=$seed 第二次导入的每条事件都应计为重复',
        );
        expect(
          target.ledger.eventIds(),
          equals(source.ledger.eventIds()),
          reason: 'seed=$seed 导入前后事件 ID 集合应一致',
        );
        expect(
          projectionFingerprint(target.ledger.allEvents()),
          equals(projectionFingerprint(source.ledger.allEvents())),
          reason: 'seed=$seed 重复导入不应改变投影',
        );
      }
    });
  });

  group('失败最小化', () {
    test('属性失败时输出可定位的最小事件集', () {
      final scenario = generateEventSet(7);
      final failing = scenario.events.any(
        (event) => event.type == 'sale.voided',
      );
      expect(failing, isTrue, reason: 'seed=7 应包含冲正事件用于构造失败');

      final minimal = minimizeFailingEvents(
        scenario.events,
        (candidate) => candidate.any((event) => event.type == 'sale.voided'),
      );
      expect(minimal, hasLength(1));
      expect(minimal.single.type, 'sale.voided');

      final message = describeMinimalEventSet(minimal);
      expect(message, contains('最小失败事件集'));
      expect(message, contains(minimal.single.eventId));
    });
  });
}
