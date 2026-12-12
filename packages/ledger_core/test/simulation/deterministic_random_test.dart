import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('DeterministicRandom', () {
    test('同一 seed 产生相同序列', () {
      final first = DeterministicRandom(12345);
      final second = DeterministicRandom(12345);
      final firstValues = <int>[
        for (var index = 0; index < 20; index++) first.nextUint32(),
      ];
      final secondValues = <int>[
        for (var index = 0; index < 20; index++) second.nextUint32(),
      ];
      expect(firstValues, secondValues);
    });

    test('不同 seed 产生不同序列', () {
      final first = DeterministicRandom(1);
      final second = DeterministicRandom(2);
      expect(
        <int>[for (var index = 0; index < 10; index++) first.nextUint32()],
        isNot(<int>[
          for (var index = 0; index < 10; index++) second.nextUint32(),
        ]),
      );
    });

    test('nextInt 与 rangeInclusive 在边界内', () {
      final random = DeterministicRandom(7);
      for (var index = 0; index < 1000; index++) {
        expect(random.nextInt(10), inInclusiveRange(0, 9));
      }
      for (var index = 0; index < 1000; index++) {
        expect(random.rangeInclusive(-5, 5), inInclusiveRange(-5, 5));
      }
    });

    test('chance 在 0 与 1 边界稳定', () {
      final random = DeterministicRandom(9);
      expect(random.chance(0), isFalse);
      expect(random.chance(1), isTrue);
    });

    test('mixSeed 对相同输入稳定且不同 salt 分离', () {
      expect(mixSeed(42, 1), mixSeed(42, 1));
      expect(mixSeed(42, 1), isNot(mixSeed(42, 2)));
    });
  });
}
