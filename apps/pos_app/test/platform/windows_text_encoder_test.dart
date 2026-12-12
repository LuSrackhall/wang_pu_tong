import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/platform/windows/windows_text_encoder.dart';

void main() {
  test(
    'GBK 编码全角人民币符号与中文不产生问号',
    () {
      const WindowsGbkTextEncoder encoder = WindowsGbkTextEncoder();

      final List<int> yuan = encoder.encode('￥');
      expect(yuan, isNotEmpty);
      expect(yuan, isNot(contains(0x3F)));

      final List<int> cash = encoder.encode('现金');
      expect(cash, isNotEmpty);
      expect(cash, isNot(contains(0x3F)));
    },
    skip: !Platform.isWindows,
  );
}
