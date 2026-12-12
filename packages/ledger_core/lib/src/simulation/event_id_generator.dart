import 'deterministic_random.dart';

/// 为模拟事件生成确定性 UUIDv7。
///
/// 真实账本使用 [LedgerEvent.create] 默认的 UUIDv7 生成器（依赖真实时间）；
/// 模拟器必须用虚拟时间与 seed 派生 ID，才能保证同一 seed 的完整事件集可复现。
class DeterministicEventIdGenerator {
  DeterministicEventIdGenerator({required this.seed});

  final int seed;
  int _counter = 0;

  String next({required DateTime timestamp, required int deviceIndex}) {
    _counter++;
    final timeMs = timestamp.toUtc().millisecondsSinceEpoch & 0xFFFFFFFFFFFF;
    final timeHex = timeMs.toRadixString(16).padLeft(12, '0');
    final random = DeterministicRandom(
      mixSeed(seed ^ (deviceIndex * 0x9E3779B1), _counter),
    );
    final group3 = 0x7000 | (random.nextUint32() & 0x0FFF);
    final group4 = 0x8000 | (random.nextUint32() & 0x3FFF);
    final group5 =
        random.nextUint32().toRadixString(16).padLeft(8, '0') +
        (random.nextUint32() & 0xFFFF).toRadixString(16).padLeft(4, '0');
    return '${timeHex.substring(0, 8)}-${timeHex.substring(8, 12)}'
        '-${group3.toRadixString(16).padLeft(4, '0')}'
        '-${group4.toRadixString(16).padLeft(4, '0')}'
        '-$group5';
  }
}
