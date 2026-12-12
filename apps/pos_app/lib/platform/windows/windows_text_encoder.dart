import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../pos_hardware.dart';
import 'esc_pos_builder.dart';

/// 通过 Windows 代码页 936（GBK）编码文本。
///
/// 中文 ESC/POS 小票打印机普遍要求 GBK 字节，而 Dart 内置编码不支持
/// GBK，这里直接调用 Win32 `WideCharToMultiByte` 完成转换。
class WindowsGbkTextEncoder implements EscPosTextEncoder {
  const WindowsGbkTextEncoder();

  static const int _gbkCodePage = 936;

  @override
  Uint8List encode(String text) {
    if (text.isEmpty) {
      return Uint8List(0);
    }
    final Pointer<Utf16> wide = text.toNativeUtf16();
    try {
      final Win32Result<int> sizeResult = WideCharToMultiByte(
        _gbkCodePage,
        0,
        PCWSTR(wide),
        -1,
        null,
        0,
        null,
        null,
      );
      if (sizeResult.error != ERROR_SUCCESS || sizeResult.value <= 1) {
        throw HardwareException('GBK 编码失败（错误码 ${sizeResult.error}）');
      }
      final int bufferSize = sizeResult.value;
      final Pointer<Uint8> buffer = calloc<Uint8>(bufferSize);
      try {
        final Win32Result<int> result = WideCharToMultiByte(
          _gbkCodePage,
          0,
          PCWSTR(wide),
          -1,
          PSTR(buffer.cast<Utf8>()),
          bufferSize,
          null,
          null,
        );
        if (result.error != ERROR_SUCCESS || result.value <= 1) {
          throw HardwareException('GBK 编码失败（错误码 ${result.error}）');
        }
        return Uint8List.fromList(
          buffer.asTypedList(result.value).sublist(0, result.value - 1),
        );
      } finally {
        calloc.free(buffer);
      }
    } finally {
      calloc.free(wide);
    }
  }
}
