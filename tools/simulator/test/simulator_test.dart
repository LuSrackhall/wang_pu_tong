import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  test('模拟器依赖的 ledger_core 可导入', () {
    expect(ledgerCoreVersion, isNotEmpty);
  });
}
