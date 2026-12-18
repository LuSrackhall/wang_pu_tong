import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('Money', () {
    test('以整数分存储，fromYuan 四舍五入到分', () {
      expect(Money.fromYuan(19.99).cents, 1999);
      expect(Money.fromYuan(0).cents, 0);
      expect(Money.fromYuan(0.1).cents, 10);
      expect(Money.fromYuan(-2.5).cents, -250);
    });

    test('tryParseYuan 解析成功与非法输入', () {
      expect(Money.tryParseYuan('12.34'), Money.cents(1234));
      expect(Money.tryParseYuan(' -0.5 '), Money.cents(-50));
      expect(Money.tryParseYuan('abc'), isNull);
    });

    test('整数分加减不产生浮点误差', () {
      final Money a = Money.fromYuan(0.1);
      final Money b = Money.fromYuan(0.2);
      expect((a + b).cents, 30);
      expect(a + b, Money.fromYuan(0.3));
      expect((Money.fromYuan(10) - Money.fromYuan(9.99)).cents, 1);
      expect((-Money.fromYuan(1.5)).cents, -150);
      expect(Money.fromYuan(-3).abs(), Money.fromYuan(3));
    });

    test('超过 double 安全整数范围仍精确保留分', () {
      final Money large = Money.cents(9007199254740993);
      expect((large + Money.cents(1)).cents, 9007199254740994);
      expect(large == Money.cents(9007199254740993), isTrue);
    });

    test('按数量缩放与按比例分摊四舍五入到分', () {
      expect((Money.cents(333) * 3).cents, 999);
      expect((Money.cents(1) * 0.5).cents, 1);
      expect((Money.cents(100) / 3).cents, 33);
    });

    test('比较与格式化', () {
      expect(Money.cents(1) < Money.cents(2), isTrue);
      expect(Money.cents(2) > Money.cents(1), isTrue);
      expect(Money.cents(2) >= Money.cents(2), isTrue);
      expect(Money.cents(1).compareTo(Money.cents(2)), lessThan(0));
      expect(Money.zero.isZero, isTrue);
      expect(Money.cents(-1).isNegative, isTrue);
      expect(Money.fromYuan(12.3).toString(), '12.30');
      expect(Money.cents(1234).toYuan(), 12.34);
    });
  });
}
