import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('Hlc.now', () {
    final base = DateTime.utc(2026, 1, 2, 3, 4, 5, 678);

    test('首次生成使用当前物理时间且逻辑计数为 0', () {
      final hlc = Hlc.now(deviceId: 'device-a', now: base);

      expect(hlc.physical, base.millisecondsSinceEpoch);
      expect(hlc.logical, 0);
      expect(hlc.deviceId, 'device-a');
    });

    test('同一毫秒内连续生成时逻辑计数严格递增', () {
      final first = Hlc.now(deviceId: 'device-a', now: base);
      final second = Hlc.now(deviceId: 'device-a', previous: first, now: base);
      final third = Hlc.now(deviceId: 'device-a', previous: second, now: base);

      expect(
        <int>[first.logical, second.logical, third.logical],
        <int>[0, 1, 2],
      );
      expect(first.physical, base.millisecondsSinceEpoch);
      expect(second.physical, base.millisecondsSinceEpoch);
      expect(third.physical, base.millisecondsSinceEpoch);
      expect(first.compareTo(second), lessThan(0));
      expect(second.compareTo(third), lessThan(0));
    });

    test('物理时间前进后逻辑计数归零', () {
      final first = Hlc.now(deviceId: 'device-a', now: base);
      final next = Hlc.now(
        deviceId: 'device-a',
        previous: first,
        now: base.add(const Duration(milliseconds: 1)),
      );

      expect(next.physical, base.millisecondsSinceEpoch + 1);
      expect(next.logical, 0);
    });

    test('时钟回拨时保留上一物理时间并递增逻辑计数', () {
      final first = Hlc.now(deviceId: 'device-a', now: base);
      final afterRollback = Hlc.now(
        deviceId: 'device-a',
        previous: first,
        now: base.subtract(const Duration(seconds: 5)),
      );

      expect(afterRollback.physical, base.millisecondsSinceEpoch);
      expect(afterRollback.logical, 1);
      expect(first.compareTo(afterRollback), lessThan(0));
    });
  });

  group('Hlc.receive', () {
    const localDevice = 'device-local';

    test('本地与远端物理时间相同则取最大逻辑计数加一', () {
      final local = Hlc(physical: 1000, logical: 2, deviceId: localDevice);
      final remote = Hlc(physical: 1000, logical: 7, deviceId: 'device-remote');
      final merged = Hlc.receive(
        local: local,
        remote: remote,
        deviceId: localDevice,
        now: DateTime.utc(1970),
      );

      expect(merged.physical, 1000);
      expect(merged.logical, 8);
      expect(merged.deviceId, localDevice);
    });

    test('本地物理时间最大时本地逻辑计数加一', () {
      final local = Hlc(physical: 2000, logical: 3, deviceId: localDevice);
      final remote = Hlc(physical: 1000, logical: 9, deviceId: 'device-remote');
      final merged = Hlc.receive(
        local: local,
        remote: remote,
        deviceId: localDevice,
        now: DateTime.utc(1970),
      );

      expect(merged.physical, 2000);
      expect(merged.logical, 4);
    });

    test('远端物理时间最大时远端逻辑计数加一', () {
      final local = Hlc(physical: 1000, logical: 9, deviceId: localDevice);
      final remote = Hlc(physical: 2000, logical: 3, deviceId: 'device-remote');
      final merged = Hlc.receive(
        local: local,
        remote: remote,
        deviceId: localDevice,
        now: DateTime.utc(1970),
      );

      expect(merged.physical, 2000);
      expect(merged.logical, 4);
    });

    test('当前时间领先时直接使用当前时间并归零逻辑计数', () {
      final local = Hlc(physical: 1000, logical: 9, deviceId: localDevice);
      final remote = Hlc(physical: 2000, logical: 3, deviceId: 'device-remote');
      final merged = Hlc.receive(
        local: local,
        remote: remote,
        deviceId: localDevice,
        now: DateTime.utc(1970, 1, 1, 0, 0, 5),
      );

      expect(merged.physical, 5000);
      expect(merged.logical, 0);
    });

    test('接收结果对相同输入确定且与设备顺序无关', () {
      final a = Hlc(physical: 1000, logical: 1, deviceId: 'device-a');
      final b = Hlc(physical: 1000, logical: 1, deviceId: 'device-b');
      final now = DateTime.utc(1970);

      final ab = Hlc.receive(
        local: a,
        remote: b,
        deviceId: 'device-a',
        now: now,
      );
      final ba = Hlc.receive(
        local: b,
        remote: a,
        deviceId: 'device-a',
        now: now,
      );

      expect(ab, ba);
    });
  });

  group('Hlc 比较与序列化', () {
    test('先比较物理时间，再比较逻辑计数，最后按设备 ID 字典序', () {
      final base = Hlc(physical: 100, logical: 1, deviceId: 'device-b');

      expect(
        base.compareTo(Hlc(physical: 99, logical: 9, deviceId: 'device-z')),
        greaterThan(0),
      );
      expect(
        base.compareTo(Hlc(physical: 100, logical: 0, deviceId: 'device-z')),
        greaterThan(0),
      );
      expect(
        base.compareTo(Hlc(physical: 100, logical: 1, deviceId: 'device-a')),
        greaterThan(0),
      );
      expect(
        base.compareTo(Hlc(physical: 101, logical: 0, deviceId: 'device-a')),
        lessThan(0),
      );
    });

    test('相同字段的值相等且哈希一致', () {
      final first = Hlc(physical: 100, logical: 2, deviceId: 'device-a');
      final second = Hlc(physical: 100, logical: 2, deviceId: 'device-a');

      expect(first, equals(second));
      expect(first.hashCode, equals(second.hashCode));
      expect(first.toString(), '100.2@device-a');
    });

    test('JSON 往返保持字段一致', () {
      final hlc = Hlc(physical: 123456789, logical: 42, deviceId: 'device-a');

      expect(Hlc.fromJson(hlc.toJson()), equals(hlc));
    });

    test('非法 JSON 抛出 FormatException', () {
      expect(
        () => Hlc.fromJson(<String, Object?>{
          'physical': '100',
          'logical': 0,
          'device_id': 'a',
        }),
        throwsFormatException,
      );
      expect(
        () => Hlc.fromJson(<String, Object?>{'physical': 100, 'logical': 0}),
        throwsFormatException,
      );
    });

    test('构造时拒绝负数与空设备 ID', () {
      expect(
        () => Hlc(physical: -1, logical: 0, deviceId: 'a'),
        throwsArgumentError,
      );
      expect(
        () => Hlc(physical: 0, logical: -1, deviceId: 'a'),
        throwsArgumentError,
      );
      expect(
        () => Hlc(physical: 0, logical: 0, deviceId: '  '),
        throwsArgumentError,
      );
    });
  });
}
