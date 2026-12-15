import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/scanner/barcode_scan_subscription.dart';
import 'package:pos_app/platform/pos_hardware.dart';

class _FakeScanner implements BarcodeScanner {
  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();
  int startCount = 0;
  int stopCount = 0;
  int failuresRemaining = 0;
  bool running = false;

  @override
  bool get isRunning => running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {
    startCount += 1;
    if (failuresRemaining > 0) {
      failuresRemaining -= 1;
      throw const HardwareException('无法打开串口 COM9');
    }
    running = true;
  }

  @override
  Future<void> stop() async {
    stopCount += 1;
    running = false;
  }

  void emit(String code) {
    _controller.add(ScanEvent(code: code, scannedAt: DateTime.utc(2026)));
  }

  Future<void> close() => _controller.close();
}

class _FakePosHardware implements PosHardware {
  @override
  final _FakeScanner scanner = _FakeScanner();

  @override
  bool get isSupported => true;

  @override
  PosReceiptPrinter get printer => throw UnimplementedError();

  @override
  CashDrawer get cashDrawer => throw UnimplementedError();

  @override
  CustomerDisplay get customerDisplay => throw UnimplementedError();

  @override
  Future<void> dispose() async {}
}

void main() {
  test('bind 启动扫码枪并转发扫码事件，dispose 停止扫码枪', () async {
    final _FakePosHardware hardware = _FakePosHardware();
    final List<String> events = <String>[];
    final BarcodeScanSubscription subscription = BarcodeScanSubscription(
      onScan: (ScanEvent event) => events.add(event.code),
    );

    subscription.bind(hardware);
    await pumpEventQueue();
    expect(hardware.scanner.startCount, 1);

    hardware.scanner.emit('6901234567892');
    await pumpEventQueue();
    expect(events, <String>['6901234567892']);

    await subscription.dispose();
    expect(hardware.scanner.stopCount, 1);
    await hardware.scanner.close();
  });

  test('重复 bind 同一硬件不重启，切换硬件时停旧启新', () async {
    final _FakePosHardware first = _FakePosHardware();
    final _FakePosHardware second = _FakePosHardware();
    final List<String> events = <String>[];
    final BarcodeScanSubscription subscription = BarcodeScanSubscription(
      onScan: (ScanEvent event) => events.add(event.code),
    );

    subscription.bind(first);
    subscription.bind(first);
    await pumpEventQueue();
    expect(first.scanner.startCount, 1);

    subscription.bind(second);
    await pumpEventQueue();
    expect(first.scanner.stopCount, 1);
    expect(second.scanner.startCount, 1);

    first.scanner.emit('old');
    second.scanner.emit('new');
    await pumpEventQueue();
    expect(events, <String>['new']);

    await subscription.dispose();
    await first.scanner.close();
    await second.scanner.close();
  });

  test('start 失败通过 onErrorChanged 上报，retry 成功后清除', () async {
    final _FakePosHardware hardware = _FakePosHardware();
    final List<String?> errors = <String?>[];
    final BarcodeScanSubscription subscription = BarcodeScanSubscription(
      onScan: (ScanEvent event) {},
      onErrorChanged: errors.add,
    );
    hardware.scanner.failuresRemaining = 1;

    subscription.bind(hardware);
    await pumpEventQueue();
    expect(errors.last, contains('无法打开串口'));
    expect(hardware.scanner.isRunning, isFalse);

    await subscription.retry();
    expect(errors.last, isNull);
    expect(hardware.scanner.isRunning, isTrue);
    expect(hardware.scanner.startCount, 2);

    await subscription.dispose();
    await hardware.scanner.close();
  });
}
