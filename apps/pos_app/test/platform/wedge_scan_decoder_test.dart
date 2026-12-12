import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/platform/windows/windows_barcode_scanner.dart';

void main() {
  group('WedgeScanDecoder', () {
    test('快速连续输入并以回车结束识别为条码', () {
      final WedgeScanDecoder decoder = WedgeScanDecoder();
      Duration at = Duration.zero;
      for (final String character in '6901234567890'.split('')) {
        at += const Duration(milliseconds: 5);
        decoder.onCharacter(character, at);
      }
      at += const Duration(milliseconds: 5);
      final scan = decoder.onEnter(at);

      expect(scan, isNotNull);
      expect(scan!.code, '6901234567890');
    });

    test('间隔过长的输入不会拼接为条码', () {
      final WedgeScanDecoder decoder = WedgeScanDecoder();
      decoder.onCharacter('1', Duration.zero);
      decoder.onCharacter('2', const Duration(milliseconds: 10));
      decoder.onCharacter('3', const Duration(milliseconds: 500));
      final scan = decoder.onEnter(const Duration(milliseconds: 510));

      expect(scan, isNull, reason: '超时清空后只剩 3，长度不足');
    });

    test('低于最小长度的输入不产生事件', () {
      final WedgeScanDecoder decoder = WedgeScanDecoder();
      decoder.onCharacter('1', Duration.zero);
      decoder.onCharacter('2', const Duration(milliseconds: 5));
      expect(decoder.onEnter(const Duration(milliseconds: 10)), isNull);
    });

    test('回车后缓冲区复位，可连续扫码', () {
      final WedgeScanDecoder decoder = WedgeScanDecoder();
      for (final String character in 'ABC123'.split('')) {
        decoder.onCharacter(character, Duration.zero);
      }
      final first = decoder.onEnter(const Duration(milliseconds: 10));
      expect(first?.code, 'ABC123');

      for (final String character in 'XYZ789'.split('')) {
        decoder.onCharacter(character, const Duration(milliseconds: 20));
      }
      final second = decoder.onEnter(const Duration(milliseconds: 30));
      expect(second?.code, 'XYZ789');
    });

    test('忽略不可打印控制字符', () {
      final WedgeScanDecoder decoder = WedgeScanDecoder();
      decoder.onCharacter('\t', Duration.zero);
      decoder.onCharacter('A', const Duration(milliseconds: 5));
      decoder.onCharacter('B', const Duration(milliseconds: 10));
      decoder.onCharacter('C', const Duration(milliseconds: 15));
      expect(decoder.onEnter(const Duration(milliseconds: 20))?.code, 'ABC');
    });
  });
}
