import 'dart:typed_data';

import '../pos_hardware.dart';
import 'esc_pos_builder.dart';
import 'windows_serial_port.dart';
import 'windows_text_encoder.dart';

/// 串口客显（VFD）：使用通用 ESC/POS 清屏与文本指令。
///
/// 兼容常见 20×2 字符 VFD 客显；具体指令集因厂商而异，若客显
/// 仅支持自有协议，可在本类基础上扩展。
class WindowsSerialCustomerDisplay implements CustomerDisplay {
  WindowsSerialCustomerDisplay({
    required SerialPortConnection connection,
    EscPosTextEncoder? textEncoder,
  }) : _connection = connection,
       _textEncoder = textEncoder ?? const WindowsGbkTextEncoder();

  final SerialPortConnection _connection;
  final EscPosTextEncoder _textEncoder;

  @override
  Future<void> showLines(List<String> lines) async {
    final EscPosBuilder builder = EscPosBuilder(textEncoder: _textEncoder)
      ..initialize()
      // 0x0C 清屏，多数 VFD 客显通用。
      ..raw(<int>[0x0C]);
    for (final String line in lines.take(4)) {
      builder.line(line);
    }
    await _write(builder.build());
  }

  @override
  Future<void> clear() async {
    await _write(Uint8List.fromList(<int>[0x0C]));
  }

  Future<void> _write(Uint8List bytes) async {
    await _connection.open();
    await _connection.write(bytes);
  }

  Future<void> close() => _connection.close();
}
