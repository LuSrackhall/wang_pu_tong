import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'barcode_scan_formats.dart';
import 'barcode_scan_session.dart';

/// 一次成功扫码的原始值与码制。
class BarcodeScanResult {
  const BarcodeScanResult({required this.rawValue, required this.format});

  final String rawValue;
  final BarcodeFormat format;
}

/// 从一次 [BarcodeCapture] 里取首个非空 rawValue 的条码。
BarcodeScanResult? barcodeScanResultFromCapture(BarcodeCapture capture) {
  for (final Barcode barcode in capture.barcodes) {
    final String? rawValue = barcode.rawValue;
    if (rawValue == null || rawValue.isEmpty) {
      continue;
    }
    return BarcodeScanResult(rawValue: rawValue, format: barcode.format);
  }
  return null;
}

/// 测试可注入的摄像头扫码控件构造器。
typedef BarcodeScanWidgetBuilder =
    Widget Function(
      BuildContext context,
      ValueChanged<BarcodeScanResult> onScan,
    );

/// 共享摄像头扫码取景组件。
class BarcodeScanView extends StatefulWidget {
  const BarcodeScanView({
    super.key,
    this.formats = kRetailBarcodeFormats,
    this.detectionSpeed = DetectionSpeed.noDuplicates,
    required this.onScan,
    this.onError,
  });

  final List<BarcodeFormat> formats;
  final DetectionSpeed detectionSpeed;
  final ValueChanged<BarcodeScanResult> onScan;
  final ValueChanged<Object>? onError;

  @override
  State<BarcodeScanView> createState() => _BarcodeScanViewState();
}

class _BarcodeScanViewState extends State<BarcodeScanView> {
  late final MobileScannerController _controller;
  int _activationId = 0;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      autoStart: false,
      formats: widget.formats,
      detectionSpeed: widget.detectionSpeed,
    );
    unawaited(_activate());
  }

  Future<void> _activate() async {
    final int activationId = ++_activationId;
    final Completer<void> attached = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!attached.isCompleted) {
        attached.complete();
      }
    });
    await attached.future;
    if (!mounted || activationId != _activationId) {
      await BarcodeScanSession.instance.release(this);
      return;
    }
    await BarcodeScanSession.instance.acquire(
      this,
      stop: () => _controller.stop(),
      start: () => _controller.start(),
    );
    if (!mounted || activationId != _activationId) {
      await BarcodeScanSession.instance.release(this);
    }
  }

  @override
  void dispose() {
    _activationId++;
    unawaited(_releaseAndDispose());
    super.dispose();
  }

  Future<void> _releaseAndDispose() async {
    await BarcodeScanSession.instance.release(this);
    await _controller.dispose();
  }

  void _handleDetection(BarcodeCapture capture) {
    final BarcodeScanResult? result = barcodeScanResultFromCapture(capture);
    if (result != null) {
      widget.onScan(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MobileScanner(
      controller: _controller,
      onDetect: _handleDetection,
      onDetectError: (Object error, StackTrace stackTrace) {
        widget.onError?.call(error);
      },
      errorBuilder: (BuildContext context, MobileScannerException error) {
        final String message =
            error.errorDetails?.message ?? error.errorCode.message;
        return Center(child: Text('扫码失败：$message'));
      },
    );
  }
}

/// 打开共享摄像头扫码对话框；成功返回扫码结果，取消返回 null。
Future<BarcodeScanResult?> showBarcodeScanDialog(
  BuildContext context, {
  List<BarcodeFormat> formats = kRetailBarcodeFormats,
  DetectionSpeed detectionSpeed = DetectionSpeed.noDuplicates,
  BarcodeScanWidgetBuilder? scannerBuilder,
  String title = '扫描条码',
}) async {
  await BarcodeScanSession.instance.suspendActive();
  if (!context.mounted) {
    return null;
  }
  return showDialog<BarcodeScanResult>(
    context: context,
    builder: (BuildContext dialogContext) => _BarcodeScanDialog(
      formats: formats,
      detectionSpeed: detectionSpeed,
      scannerBuilder: scannerBuilder,
      title: title,
    ),
  );
}

class _BarcodeScanDialog extends StatefulWidget {
  const _BarcodeScanDialog({
    required this.formats,
    required this.detectionSpeed,
    required this.title,
    this.scannerBuilder,
  });

  final List<BarcodeFormat> formats;
  final DetectionSpeed detectionSpeed;
  final String title;
  final BarcodeScanWidgetBuilder? scannerBuilder;

  @override
  State<_BarcodeScanDialog> createState() => _BarcodeScanDialogState();
}

class _BarcodeScanDialogState extends State<_BarcodeScanDialog> {
  String? _errorMessage;

  void _handleResult(BarcodeScanResult result) {
    Navigator.of(context).pop(result);
  }

  void _handleError(Object error) {
    if (mounted) {
      setState(() => _errorMessage = '扫码失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget scanner =
        widget.scannerBuilder?.call(context, _handleResult) ??
        BarcodeScanView(
          formats: widget.formats,
          detectionSpeed: widget.detectionSpeed,
          onScan: _handleResult,
          onError: _handleError,
        );
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              widget.title,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          SizedBox(height: 280, child: scanner),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _errorMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: TextButton(
                key: const ValueKey<String>('barcode-scan-cancel'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
