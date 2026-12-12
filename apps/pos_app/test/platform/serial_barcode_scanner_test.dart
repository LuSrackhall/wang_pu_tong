import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/platform/pos_hardware.dart';
import 'package:pos_app/platform/windows/serial_barcode_scanner.dart';
import 'package:pos_app/platform/windows/windows_serial_port.dart';

class _FakeSerialPortConnection implements SerialPortConnection {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();
  final List<Uint8List> written = <Uint8List>[];
  bool opened = false;
  bool closed = false;

  @override
  Stream<Uint8List> get data => _controller.stream;

  void emit(List<int> bytes) {
    _controller.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> open() async {
    opened = true;
  }

  @override
  Future<void> write(Uint8List bytes) async {
    written.add(bytes);
  }

  @override
  Future<void> close() async {
    closed = true;
    await _controller.close();
  }
}

class _FailingOnceSerialPortConnection implements SerialPortConnection {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();
  int openAttempts = 0;

  @override
  Stream<Uint8List> get data => _controller.stream;

  void emit(List<int> bytes) {
    _controller.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> open() async {
    openAttempts += 1;
    if (openAttempts == 1) {
      throw const HardwareException('无法打开串口 COM9（错误码 5）');
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {}

  @override
  Future<void> close() async {
    await _controller.close();
  }
}

void main() {
  test('串口扫码按行拆分并支持分片到达', () async {
    final _FakeSerialPortConnection connection = _FakeSerialPortConnection();
    final SerialBarcodeScanner scanner = SerialBarcodeScanner(
      connection: connection,
    );
    final List<ScanEvent> events = <ScanEvent>[];
    final StreamSubscription<ScanEvent> subscription = scanner.scans.listen(
      events.add,
    );
    addTearDown(() async {
      await subscription.cancel();
      await scanner.dispose();
    });

    await scanner.start();
    expect(connection.opened, isTrue);

    connection.emit(<int>[0x41, 0x42, 0x43]);
    connection.emit(<int>[0x31, 0x32, 0x33, 0x0D, 0x0A]);
    await pumpEventQueue();

    expect(events, hasLength(1));
    expect(events.single.code, 'ABC123');
  });

  test('一次数据块中的多行分别产生事件', () async {
    final _FakeSerialPortConnection connection = _FakeSerialPortConnection();
    final SerialBarcodeScanner scanner = SerialBarcodeScanner(
      connection: connection,
    );
    final List<ScanEvent> events = <ScanEvent>[];
    final StreamSubscription<ScanEvent> subscription = scanner.scans.listen(
      events.add,
    );
    addTearDown(() async {
      await subscription.cancel();
      await scanner.dispose();
    });

    await scanner.start();
    connection.emit(<int>[..._bytes('CODE1\r\n'), ..._bytes('CODE2\n')]);
    await pumpEventQueue();

    expect(events.map((ScanEvent event) => event.code), <String>[
      'CODE1',
      'CODE2',
    ]);

    await scanner.stop();
    expect(connection.closed, isTrue);
  });

  test('打开失败后可重试并恢复运行', () async {
    final _FailingOnceSerialPortConnection connection =
        _FailingOnceSerialPortConnection();
    final SerialBarcodeScanner scanner = SerialBarcodeScanner(
      connection: connection,
    );
    final List<ScanEvent> events = <ScanEvent>[];
    final StreamSubscription<ScanEvent> subscription = scanner.scans.listen(
      events.add,
    );
    addTearDown(() async {
      await subscription.cancel();
      await scanner.dispose();
    });

    await expectLater(
      scanner.start(),
      throwsA(
        isA<HardwareException>().having(
          (HardwareException error) => error.message,
          'message',
          contains('COM9'),
        ),
      ),
    );
    expect(scanner.isRunning, isFalse);
    expect(connection.openAttempts, 1);

    await scanner.start();
    expect(scanner.isRunning, isTrue);
    expect(connection.openAttempts, 2);

    connection.emit(<int>[..._bytes('RETRY123\r\n')]);
    await pumpEventQueue();
    expect(events.single.code, 'RETRY123');
  });
}

List<int> _bytes(String value) => value.codeUnits;
