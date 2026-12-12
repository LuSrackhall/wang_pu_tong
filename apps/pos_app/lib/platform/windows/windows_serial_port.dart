import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../pos_hardware.dart';

/// 串口连接抽象，便于测试注入。
abstract interface class SerialPortConnection {
  Stream<Uint8List> get data;

  Future<void> open();

  Future<void> write(Uint8List bytes);

  Future<void> close();
}

/// 基于 Win32 串口 API 的连接实现（Windows 专用）。
///
/// 使用 `CreateFile("\\\\.\\COMx")` 打开端口，`BuildCommDCB`/`SetCommState`
/// 配置 8-N-1，并以非阻塞超时轮询读取字节。
class WindowsSerialPortConnection implements SerialPortConnection {
  WindowsSerialPortConnection({required this.portName, this.baudRate = 9600});

  final String portName;
  final int baudRate;

  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();

  HANDLE? _handle;
  Pointer<Uint8>? _readBuffer;
  Pointer<Uint32>? _bytesRead;
  Timer? _pollTimer;
  bool _polling = false;

  @override
  Stream<Uint8List> get data => _controller.stream;

  @override
  Future<void> open() async {
    if (_handle != null) {
      return;
    }
    if (portName.trim().isEmpty) {
      throw const HardwareException('未配置串口');
    }
    final PCWSTR path = '\\\\.\\${portName.trim()}'.toPcwstr();
    try {
      final Win32Result<HANDLE> createResult = CreateFile(
        path,
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_NONE,
        null,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        null,
      );
      if (createResult.error != ERROR_SUCCESS || !createResult.value.isValid) {
        throw HardwareException(
          '无法打开串口 ${portName.trim()}（错误码 ${createResult.error}）',
        );
      }
      _handle = createResult.value;
    } finally {
      free(path);
    }

    final Pointer<DCB> dcb = calloc<DCB>();
    final Pointer<COMMTIMEOUTS> timeouts = calloc<COMMTIMEOUTS>();
    try {
      dcb.ref.DCBlength = sizeOf<DCB>();
      final PCWSTR dcbConfig = 'baud=$baudRate parity=n data=8 stop=1'
          .toPcwstr();
      try {
        final Win32Result<bool> buildResult = BuildCommDCB(dcbConfig, dcb);
        if (buildResult.error != ERROR_SUCCESS || !buildResult.value) {
          throw HardwareException('串口参数无效：$baudRate 8-N-1');
        }
      } finally {
        free(dcbConfig);
      }
      final Win32Result<bool> stateResult = SetCommState(_handle!, dcb);
      if (stateResult.error != ERROR_SUCCESS || !stateResult.value) {
        throw HardwareException('配置串口失败（错误码 ${stateResult.error}）');
      }

      timeouts.ref
        ..ReadIntervalTimeout = 0xFFFFFFFF
        ..ReadTotalTimeoutMultiplier = 0
        ..ReadTotalTimeoutConstant = 0
        ..WriteTotalTimeoutMultiplier = 0
        ..WriteTotalTimeoutConstant = 100;
      final Win32Result<bool> timeoutResult = SetCommTimeouts(
        _handle!,
        timeouts,
      );
      if (timeoutResult.error != ERROR_SUCCESS || !timeoutResult.value) {
        throw HardwareException('配置串口超时失败（错误码 ${timeoutResult.error}）');
      }
    } catch (_) {
      await close();
      rethrow;
    } finally {
      calloc
        ..free(dcb)
        ..free(timeouts);
    }

    _readBuffer = calloc<Uint8>(256);
    _bytesRead = calloc<Uint32>();
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => _poll(),
    );
  }

  void _poll() {
    final HANDLE? handle = _handle;
    final Pointer<Uint8>? buffer = _readBuffer;
    final Pointer<Uint32>? bytesRead = _bytesRead;
    if (handle == null || buffer == null || bytesRead == null || _polling) {
      return;
    }
    _polling = true;
    try {
      final Win32Result<bool> result = ReadFile(
        handle,
        buffer,
        256,
        bytesRead,
        null,
      );
      if (result.error == ERROR_SUCCESS &&
          result.value &&
          bytesRead.value > 0) {
        _controller.add(
          Uint8List.fromList(buffer.asTypedList(bytesRead.value)),
        );
      }
    } finally {
      _polling = false;
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {
    final HANDLE? handle = _handle;
    if (handle == null) {
      throw const HardwareException('串口尚未打开');
    }
    final Pointer<Uint8> buffer = calloc<Uint8>(bytes.length);
    final Pointer<Uint32> written = calloc<Uint32>();
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final Win32Result<bool> result = WriteFile(
        handle,
        buffer,
        bytes.length,
        written,
        null,
      );
      if (result.error != ERROR_SUCCESS || !result.value) {
        throw HardwareException('串口写入失败（错误码 ${result.error}）');
      }
    } finally {
      calloc
        ..free(buffer)
        ..free(written);
    }
  }

  @override
  Future<void> close() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    final HANDLE? handle = _handle;
    _handle = null;
    if (handle != null) {
      CloseHandle(handle);
    }
    final Pointer<Uint8>? buffer = _readBuffer;
    final Pointer<Uint32>? bytesRead = _bytesRead;
    _readBuffer = null;
    _bytesRead = null;
    if (buffer != null) {
      calloc.free(buffer);
    }
    if (bytesRead != null) {
      calloc.free(bytesRead);
    }
  }
}
