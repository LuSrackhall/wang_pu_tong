import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/platform/windows/esc_pos_builder.dart';
import 'package:pos_app/platform/windows/windows_customer_display.dart';
import 'package:pos_app/platform/windows/windows_serial_port.dart';

class _RecordingSerialConnection implements SerialPortConnection {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();
  final List<Uint8List> written = <Uint8List>[];
  bool opened = false;

  @override
  Stream<Uint8List> get data => _controller.stream;

  @override
  Future<void> open() async => opened = true;

  @override
  Future<void> write(Uint8List bytes) async => written.add(bytes);

  @override
  Future<void> close() async {}
}

void main() {
  test('客显显示先清屏再按行输出文本', () async {
    final _RecordingSerialConnection connection = _RecordingSerialConnection();
    final WindowsSerialCustomerDisplay display = WindowsSerialCustomerDisplay(
      connection: connection,
      textEncoder: const Utf8EscPosTextEncoder(),
    );

    await display.showLines(<String>['合计 ¥5.00', '商品 2 件']);

    expect(connection.opened, isTrue);
    expect(connection.written, hasLength(1));
    final String text = utf8.decode(
      connection.written.single,
      allowMalformed: true,
    );
    expect(connection.written.single[0], 0x1B);
    expect(connection.written.single[1], 0x40);
    expect(connection.written.single[2], 0x0C);
    expect(text, contains('合计 ¥5.00'));
    expect(text, contains('商品 2 件'));
  });

  test('客显清屏发送单独的 0x0C', () async {
    final _RecordingSerialConnection connection = _RecordingSerialConnection();
    final WindowsSerialCustomerDisplay display = WindowsSerialCustomerDisplay(
      connection: connection,
    );

    await display.clear();

    expect(connection.written.single, <int>[0x0C]);
  });
}
