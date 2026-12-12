/// 确定性伪随机数生成器。
///
/// 使用 xorshift32 算法并显式做 32 位掩码运算，保证同一 seed 在不同平台、
/// 不同 Dart 版本上产生完全相同的序列，从而让模拟结果可以按 seed 复现。
class DeterministicRandom {
  DeterministicRandom(int seed) : _state = _normalizeSeed(seed);

  int _state;

  static int _normalizeSeed(int seed) {
    final mixed = mixSeed(seed, 0x5F356495);
    return mixed == 0 ? 0x6D2B79F5 : mixed;
  }

  /// 生成下一个 32 位无符号随机数。
  int nextUint32() {
    var x = _state;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    _state = x & 0xFFFFFFFF;
    return _state;
  }

  /// 返回 `[0, maxExclusive)` 内的整数。
  ///
  /// 使用取模带来的偏差对模拟场景生成可以忽略，换取跨平台可复现。
  int nextInt(int maxExclusive) {
    if (maxExclusive <= 0) {
      throw ArgumentError.value(
        maxExclusive,
        'maxExclusive',
        'must be positive',
      );
    }
    return nextUint32() % maxExclusive;
  }

  /// 返回 `[minInclusive, maxInclusive]` 内的整数。
  int rangeInclusive(int minInclusive, int maxInclusive) {
    if (maxInclusive < minInclusive) {
      throw ArgumentError(
        'maxInclusive ($maxInclusive) must be >= minInclusive ($minInclusive)',
      );
    }
    return minInclusive + nextInt(maxInclusive - minInclusive + 1);
  }

  /// 返回 `[0, 1)` 内的浮点数。
  double nextDouble() => nextUint32() / 0x100000000;

  /// 以 [probability] 的概率返回 true。
  bool chance(double probability) {
    if (probability <= 0) {
      return false;
    }
    if (probability >= 1) {
      return true;
    }
    return nextDouble() < probability;
  }

  /// 从非空列表中按均匀分布取一个元素。
  T pick<T>(List<T> items) {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'must not be empty');
    }
    return items[nextInt(items.length)];
  }
}

/// 把 [seed] 与 [salt] 混合成新的 32 位种子，用于派生独立随机流。
int mixSeed(int seed, int salt) {
  var x = (seed ^ salt) & 0xFFFFFFFF;
  x = (((x >> 16) ^ x) * 0x45D9F3B) & 0xFFFFFFFF;
  x = (((x >> 16) ^ x) * 0x45D9F3B) & 0xFFFFFFFF;
  return ((x >> 16) ^ x) & 0xFFFFFFFF;
}
