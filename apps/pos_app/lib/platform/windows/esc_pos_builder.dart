import 'dart:convert';
import 'dart:typed_data';

/// ESC/POS 文本编码器。
abstract interface class EscPosTextEncoder {
  Uint8List encode(String text);
}

/// UTF-8 编码，适用于支持 UTF-8 的打印机与测试。
class Utf8EscPosTextEncoder implements EscPosTextEncoder {
  const Utf8EscPosTextEncoder();

  @override
  Uint8List encode(String text) => Uint8List.fromList(utf8.encode(text));
}

/// Latin-1 编码，非 Latin-1 字符替换为 `?`。
///
/// 仅用于不涉及中文的简单打印场景或测试。
class Latin1EscPosTextEncoder implements EscPosTextEncoder {
  const Latin1EscPosTextEncoder();

  @override
  Uint8List encode(String text) {
    return Uint8List.fromList(
      text.runes.map<int>((int rune) => rune <= 0xFF ? rune : 0x3F).toList(),
    );
  }
}

/// 对齐方式。
enum EscPosAlignment {
  left(0),
  center(1),
  right(2);

  const EscPosAlignment(this.code);

  final int code;
}

/// ESC/POS 指令构建器。
///
/// 只负责字节拼接，不依赖 Flutter/平台 API，便于单元测试。
class EscPosBuilder {
  EscPosBuilder({EscPosTextEncoder? textEncoder})
    : _encoder = textEncoder ?? const Utf8EscPosTextEncoder();

  final EscPosTextEncoder _encoder;
  final BytesBuilder _bytes = BytesBuilder(copy: false);

  EscPosBuilder raw(List<int> bytes) {
    _bytes.add(bytes);
    return this;
  }

  /// `ESC @` 初始化打印机，清空缓冲区并复位格式。
  EscPosBuilder initialize() => raw(<int>[0x1B, 0x40]);

  /// `ESC a n` 设置对齐方式。
  EscPosBuilder align(EscPosAlignment alignment) =>
      raw(<int>[0x1B, 0x61, alignment.code]);

  /// `ESC E n` 设置加粗。
  EscPosBuilder bold(bool enabled) => raw(<int>[0x1B, 0x45, enabled ? 1 : 0]);

  /// `GS ! n` 设置字符倍宽倍高；0x11 表示宽高各两倍。
  EscPosBuilder doubleSize(bool enabled) =>
      raw(<int>[0x1D, 0x21, enabled ? 0x11 : 0x00]);

  /// 写入文本（按构造时的编码器编码）。
  EscPosBuilder text(String value) {
    _bytes.add(_encoder.encode(value));
    return this;
  }

  /// 写入一行文本。
  EscPosBuilder line([String value = '']) => text('$value\n');

  /// `ESC d n` 走纸 n 行。
  EscPosBuilder feed([int lines = 1]) => raw(<int>[0x1B, 0x64, lines]);

  /// `GS V B 0` 半切纸并走纸。
  EscPosBuilder cut() => raw(<int>[0x1D, 0x56, 0x42, 0x00]);

  /// `ESC p m t1 t2` 钱箱开箱脉冲。
  ///
  /// [connector] 0 表示钱箱接口引脚 2，1 表示引脚 5；
  /// [onTime] / [offTime] 单位为 10ms。
  EscPosBuilder kickCashDrawer({
    int connector = 0,
    int onTime = 25,
    int offTime = 250,
  }) => raw(<int>[0x1B, 0x70, connector, onTime, offTime]);

  Uint8List build() => _bytes.toBytes();
}
