import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../pos_hardware.dart';

/// 原始打印传输抽象：把字节直接送到打印机，便于测试注入。
abstract interface class RawPrinterTransport {
  Future<void> printRaw({required String printerName, required Uint8List data});
}

/// 通过 Windows 打印后台（winspool）以 RAW 数据类型发送字节。
///
/// 适用于已安装的 USB/网络小票打印机：驱动只负责把原始 ESC/POS 字节
/// 透传给设备，不做 GDI 渲染。
class WindowsRawPrinter implements RawPrinterTransport {
  const WindowsRawPrinter();

  @override
  Future<void> printRaw({
    required String printerName,
    required Uint8List data,
  }) async {
    final String name = printerName.trim();
    if (name.isEmpty) {
      throw const HardwareException('未配置小票打印机');
    }
    if (data.isEmpty) {
      return;
    }

    final PCWSTR printerNamePtr = name.toPcwstr();
    final Pointer<Pointer> handlePtr = calloc<Pointer>();
    final Pointer<DOC_INFO_1> docInfo = calloc<DOC_INFO_1>();
    final Pointer<Uint8> buffer = calloc<Uint8>(data.length);
    final Pointer<Uint32> written = calloc<Uint32>();
    PCWSTR? docNamePtr;
    PCWSTR? dataTypePtr;
    int? printerHandle;

    try {
      final Win32Result<bool> openResult = OpenPrinter(
        printerNamePtr,
        handlePtr,
        null,
      );
      if (openResult.error != ERROR_SUCCESS || !openResult.value) {
        throw HardwareException('无法打开打印机「$name」（错误码 ${openResult.error}）');
      }
      final PRINTER_HANDLE printerHandleValue = PRINTER_HANDLE(handlePtr.value);
      printerHandle = printerHandleValue.address;

      docNamePtr = '旺铺通小票'.toPcwstr();
      dataTypePtr = 'RAW'.toPcwstr();
      docInfo.ref
        ..pDocName = PWSTR(docNamePtr.cast<Utf16>())
        ..pDatatype = PWSTR(dataTypePtr.cast<Utf16>());

      final int jobId = StartDocPrinter(printerHandleValue, 1, docInfo);
      if (jobId == 0) {
        throw HardwareException('创建打印任务失败（错误码 ${GetLastError()}）');
      }
      try {
        if (!StartPagePrinter(printerHandleValue)) {
          throw HardwareException('启动打印页失败（错误码 ${GetLastError()}）');
        }
        try {
          buffer.asTypedList(data.length).setAll(0, data);
          final bool writeOk = WritePrinter(
            printerHandleValue,
            buffer.cast(),
            data.length,
            written,
          );
          if (!writeOk || written.value != data.length) {
            throw HardwareException('写入打印机失败（错误码 ${GetLastError()}）');
          }
        } finally {
          EndPagePrinter(printerHandleValue);
        }
      } finally {
        EndDocPrinter(printerHandleValue);
      }
    } finally {
      if (printerHandle != null) {
        ClosePrinter(PRINTER_HANDLE(Pointer.fromAddress(printerHandle)));
      }
      if (docNamePtr != null) {
        free(docNamePtr);
      }
      if (dataTypePtr != null) {
        free(dataTypePtr);
      }
      free(printerNamePtr);
      calloc
        ..free(handlePtr)
        ..free(docInfo)
        ..free(buffer)
        ..free(written);
    }
  }
}
