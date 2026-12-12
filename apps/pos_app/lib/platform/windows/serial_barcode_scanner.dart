import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../pos_hardware.dart';
import 'windows_serial_port.dart';

/// 串口条码扫描器：按行读取串口字节并转换为扫码事件。
class SerialBarcodeScanner implements BarcodeScanner {
  SerialBarcodeScanner({
    required SerialPortConnection connection,
    this.minLength = 3,
    this.maxLength = 128,
  }) : _connection = connection;

  final SerialPortConnection _connection;
  final int minLength;
  final int maxLength;

  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _subscription;
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    try {
      await _connection.open();
      _subscription = _connection.data.listen(_onData);
      _running = true;
    } catch (error) {
      _running = false;
      await _subscription?.cancel();
      _subscription = null;
      _buffer.clear();
      if (error is HardwareException) {
        rethrow;
      }
      throw HardwareException('无法打开串口：$error');
    }
  }

  void _onData(Uint8List chunk) {
    for (final int byte in chunk) {
      if (byte == 0x0D || byte == 0x0A) {
        _emitBuffer();
      } else if (byte >= 0x20 && byte != 0x7F) {
        _buffer.addByte(byte);
        if (_buffer.length > maxLength) {
          _buffer.clear();
        }
      }
    }
  }

  void _emitBuffer() {
    if (_buffer.isEmpty) {
      return;
    }
    final String code = utf8
        .decode(_buffer.toBytes(), allowMalformed: true)
        .trim();
    _buffer.clear();
    if (code.length < minLength) {
      return;
    }
    _controller.add(ScanEvent(code: code, scannedAt: DateTime.now()));
  }

  @override
  Future<void> stop() async {
    if (!_running) {
      return;
    }
    _running = false;
    await _subscription?.cancel();
    _subscription = null;
    _buffer.clear();
    await _connection.close();
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }
}
