import '../simulation/simulated_ledger.dart' show VersionVector;

/// 判断 [actual] 是否覆盖 [required] 的版本向量。
bool syncVectorCovers(VersionVector actual, VersionVector required) {
  for (final entry in required.entries) {
    if ((actual[entry.key] ?? 0) < entry.value) {
      return false;
    }
  }
  return true;
}

/// 合并两个版本向量，每个设备取最大 seq。
VersionVector mergeSyncVectors(VersionVector left, VersionVector right) {
  final merged = Map<String, int>.from(left);
  for (final entry in right.entries) {
    final current = merged[entry.key] ?? 0;
    if (entry.value > current) {
      merged[entry.key] = entry.value;
    }
  }
  return merged;
}
