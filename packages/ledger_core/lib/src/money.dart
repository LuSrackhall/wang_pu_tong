/// 以整数分为最小单位的金额值对象。
///
/// 所有金额计算都在整数分上进行，不经过浮点运算，避免 double 的舍入误差。
/// 「元」只作为输入/展示边界：进入领域层时立即转成整数分。
final class Money implements Comparable<Money> {
  const Money.cents(this.cents);

  /// 从「元」数值构造（仅用于旧数据与 UI 输入的边界）。
  ///
  /// 四舍五入到分后转为整数存储。
  factory Money.fromYuan(num yuan) => Money.cents((yuan * 100).round());

  /// 解析「元」文本为金额；非法输入返回 null。
  static Money? tryParseYuan(String source) {
    final num? yuan = num.tryParse(source.trim());
    return yuan == null ? null : Money.fromYuan(yuan);
  }

  /// 金额的整数分表示。
  final int cents;

  static const Money zero = Money.cents(0);

  bool get isZero => cents == 0;
  bool get isNegative => cents < 0;

  Money operator +(Money other) => Money.cents(cents + other.cents);
  Money operator -(Money other) => Money.cents(cents - other.cents);
  Money operator -() => Money.cents(-cents);

  /// 按数量缩放金额（数量可为小数），结果四舍五入到分。
  Money operator *(num quantity) => Money.cents((cents * quantity).round());

  /// 按比例分摊金额（如按数量分摊折扣），结果四舍五入到分。
  Money operator /(num divisor) => Money.cents((cents / divisor).round());

  Money abs() => Money.cents(cents.abs());

  @override
  int compareTo(Money other) => cents.compareTo(other.cents);

  bool operator <(Money other) => cents < other.cents;
  bool operator <=(Money other) => cents <= other.cents;
  bool operator >(Money other) => cents > other.cents;
  bool operator >=(Money other) => cents >= other.cents;

  /// 「元」数值（仅用于展示与旧版 JSON 数值兼容）。
  num toYuan() => cents / 100;

  String toStringAsFixed(int fractionDigits) =>
      toYuan().toStringAsFixed(fractionDigits);

  @override
  bool operator ==(Object other) => other is Money && other.cents == cents;

  @override
  int get hashCode => cents.hashCode;

  @override
  String toString() => toStringAsFixed(2);
}
