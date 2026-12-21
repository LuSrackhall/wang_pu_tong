import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/scanner/barcode_scan_session.dart';

/// 镜像原生 MethodChannelMobileScanner 的单会话行为：平台只保留一个
/// texture/session，第二次 start 会抛 controllerAlreadyInitialized。
class SingleSessionMobileScannerPlatform extends MobileScannerPlatform {
  bool _hasSession = false;
  int startCalls = 0;
  int stopCalls = 0;
  final List<String> events = <String>[];
  Completer<void>? _heldStart;
  Completer<void>? _heldStop;
  Object? startError;
  Object? stopError;

  bool get hasSession => _hasSession;

  void holdNextStart() {
    _heldStart = Completer<void>();
  }

  void releaseStart() {
    final Completer<void>? gate = _heldStart;
    _heldStart = null;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  void holdNextStop() {
    _heldStop = Completer<void>();
  }

  void releaseStop() {
    final Completer<void>? gate = _heldStop;
    _heldStop = null;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream =>
      Stream.value(TorchState.unavailable);

  @override
  Stream<double> get zoomScaleStateStream => Stream.value(1);

  @override
  Widget buildCameraView() => const SizedBox.shrink();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    startCalls++;
    events.add('start:$startCalls');
    final Completer<void>? gate = _heldStart;
    if (gate != null) {
      await gate.future;
      _heldStart = null;
    }
    final Object? error = startError;
    if (error != null) {
      startError = null;
      throw error;
    }
    if (_hasSession) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.controllerAlreadyInitialized,
        errorDetails: MobileScannerErrorDetails(
          message:
              'The MobileScannerController is already running. '
              'Stop it before starting again.',
        ),
      );
    }
    _hasSession = true;
    events.add('started:$startCalls');
    return MobileScannerViewAttributes(
      cameraDirection: startOptions.cameraDirection,
      currentTorchMode: TorchState.unavailable,
      size: const Size(200, 200),
      numberOfCameras: 2,
      initialDeviceOrientation: DeviceOrientation.portraitUp,
    );
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    events.add('stop:$stopCalls');
    final Completer<void>? gate = _heldStop;
    if (gate != null) {
      await gate.future;
      _heldStop = null;
    }
    _hasSession = false;
    events.add('stopped:$stopCalls');
    final Object? error = stopError;
    if (error != null) {
      stopError = null;
      throw error;
    }
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> dispose() async {
    _hasSession = false;
  }
}

class _Owner {
  _Owner(this.name);

  final String name;

  @override
  String toString() => name;
}

MobileScannerController _controller() {
  final MobileScannerController controller = MobileScannerController(
    autoStart: false,
  );
  // ignore: invalid_use_of_internal_member
  controller.attach();
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SingleSessionMobileScannerPlatform platform;

  setUp(() {
    platform = SingleSessionMobileScannerPlatform();
    MobileScannerPlatform.instance = platform;
    MobileScannerController.resetPlatformSessionOwner();
  });

  test(
    '连续 acquire：先 stop 上一个 controller 再 start 下一个，无 controllerAlreadyInitialized',
    () async {
      final MobileScannerController first = _controller();
      final MobileScannerController second = _controller();
      final _Owner ownerA = _Owner('A');
      final _Owner ownerB = _Owner('B');

      await BarcodeScanSession.instance.acquire(
        ownerA,
        stop: () => first.stop(),
        start: () => first.start(),
      );
      expect(platform.startCalls, 1);
      expect(first.value.isRunning, isTrue);
      expect(platform.hasSession, isTrue);

      await BarcodeScanSession.instance.acquire(
        ownerB,
        stop: () => second.stop(),
        start: () => second.start(),
      );

      expect(platform.events, <String>[
        'start:1',
        'started:1',
        'stop:1',
        'stopped:1',
        'start:2',
        'started:2',
      ]);
      expect(platform.startCalls, 2);
      expect(first.value.isRunning, isFalse);
      expect(second.value.isRunning, isTrue);
      expect(second.value.error, isNull);
      expect(platform.hasSession, isTrue);

      await BarcodeScanSession.instance.suspendActive();
      await first.dispose();
      await second.dispose();
    },
  );

  test('并发 acquire 串行：上一个 stop 未完成时不放行新 start', () async {
    final MobileScannerController first = _controller();
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => first.stop(),
      start: () => first.start(),
    );

    platform.holdNextStop();
    final Future<void> switching = BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );
    await pumpEventQueue();
    expect(platform.stopCalls, 1);
    expect(platform.startCalls, 1);
    expect(second.value.isRunning, isFalse);

    platform.releaseStop();
    await switching;

    expect(platform.startCalls, 2);
    expect(second.value.isRunning, isTrue);
    expect(second.value.error, isNull);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await first.dispose();
    await second.dispose();
  });

  test('同一帧两次并发 acquire 串行排队，不撞单会话守卫', () async {
    final MobileScannerController first = _controller();
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await Future.wait(<Future<void>>[
      BarcodeScanSession.instance.acquire(
        ownerA,
        stop: () => first.stop(),
        start: () => first.start(),
      ),
      BarcodeScanSession.instance.acquire(
        ownerB,
        stop: () => second.stop(),
        start: () => second.start(),
      ),
    ]);

    expect(platform.startCalls, 2);
    expect(platform.stopCalls, 1);
    expect(first.value.error, isNull);
    expect(second.value.error, isNull);
    expect(first.value.isRunning, isFalse);
    expect(second.value.isRunning, isTrue);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await first.dispose();
    await second.dispose();
  });

  test('release 非当前 owner 是 no-op，不调用 stop', () async {
    final MobileScannerController controller = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => controller.stop(),
      start: () => controller.start(),
    );
    expect(platform.startCalls, 1);

    await BarcodeScanSession.instance.release(ownerB);
    expect(platform.stopCalls, 0);
    expect(controller.value.isRunning, isTrue);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.release(ownerA);
    expect(platform.stopCalls, 1);
    expect(controller.value.isRunning, isFalse);
    expect(platform.hasSession, isFalse);

    await controller.dispose();
  });

  test('suspendActive 释放 active 持有者；无 active 时是 no-op', () async {
    final MobileScannerController controller = _controller();
    final _Owner owner = _Owner('A');

    await BarcodeScanSession.instance.suspendActive();
    expect(platform.stopCalls, 0);

    await BarcodeScanSession.instance.acquire(
      owner,
      stop: () => controller.stop(),
      start: () => controller.start(),
    );
    await BarcodeScanSession.instance.suspendActive();
    expect(platform.stopCalls, 1);
    expect(controller.value.isRunning, isFalse);
    expect(platform.hasSession, isFalse);

    await BarcodeScanSession.instance.suspendActive();
    expect(platform.stopCalls, 1);

    await controller.dispose();
  });

  test('等待租约期间 dispose：release 后不调用 start', () async {
    final MobileScannerController first = _controller();
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => first.stop(),
      start: () => first.start(),
    );

    platform.holdNextStop();
    final Future<void> switching = BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );
    await pumpEventQueue();

    // 等待租约期间第二个 view 被 dispose：先 release，再 dispose controller。
    final Future<void> releasing = BarcodeScanSession.instance.release(ownerB);
    final Future<void> disposing = second.dispose();
    platform.releaseStop();
    await switching;
    await releasing;
    await disposing;

    expect(platform.startCalls, 1);
    expect(platform.stopCalls, 1);
    expect(platform.hasSession, isFalse);
    expect(first.value.isRunning, isFalse);

    await first.dispose();
  });

  test('acquire 后 dispose：先 release 停止 active 再 dispose controller', () async {
    final MobileScannerController controller = _controller();
    final _Owner owner = _Owner('A');

    await BarcodeScanSession.instance.acquire(
      owner,
      stop: () => controller.stop(),
      start: () => controller.start(),
    );
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.release(owner);
    await controller.dispose();

    expect(platform.stopCalls, 1);
    expect(platform.hasSession, isFalse);
  });

  test('start 抛异常后队列恢复，后续 acquire 正常执行', () async {
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await expectLater(
      BarcodeScanSession.instance.acquire(
        ownerA,
        stop: () async {},
        start: () async => throw StateError('start failed'),
      ),
      throwsA(isA<StateError>()),
    );

    await BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );

    expect(second.value.isRunning, isTrue);
    expect(second.value.error, isNull);
    expect(platform.startCalls, 1);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await second.dispose();
  });

  test('平台 start 失败写入 controller error 后，后续 acquire 仍能成功', () async {
    final MobileScannerController first = _controller();
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    platform.startError = const MobileScannerException(
      errorCode: MobileScannerErrorCode.genericError,
      errorDetails: MobileScannerErrorDetails(message: 'camera denied'),
    );

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => first.stop(),
      start: () => first.start(),
    );
    expect(first.value.error?.errorCode, MobileScannerErrorCode.genericError);
    expect(platform.hasSession, isFalse);

    await BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );

    expect(second.value.isRunning, isTrue);
    expect(second.value.error, isNull);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await first.dispose();
    await second.dispose();
  });

  test('stop 抛异常后队列恢复，后续 release / acquire 正常执行', () async {
    final MobileScannerController first = _controller();
    final MobileScannerController second = _controller();
    final _Owner ownerA = _Owner('A');
    final _Owner ownerB = _Owner('B');

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => first.stop(),
      start: () => first.start(),
    );

    platform.stopError = StateError('stop failed');
    await expectLater(
      BarcodeScanSession.instance.suspendActive(),
      throwsA(isA<StateError>()),
    );

    await BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );

    expect(second.value.isRunning, isTrue);
    expect(second.value.error, isNull);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await first.dispose();
    await second.dispose();
  });
}
