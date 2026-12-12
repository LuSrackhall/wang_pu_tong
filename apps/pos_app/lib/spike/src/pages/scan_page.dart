import 'dart:io';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../metrics/metrics_service.dart';
import '../metrics/scan_latency_tracker.dart';
import '../scanner/ohos_scanner.dart';

/// Where a scanned barcode came from.
enum ScanSource { camera, manual, ohos }

class ScanPage extends StatefulWidget {
  const ScanPage({
    super.key,
    required this.store,
    required this.deviceId,
    required this.metrics,
  });

  final SqliteEventStore store;
  final String deviceId;
  final MetricsService metrics;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final TextEditingController _manualController = TextEditingController();
  final ScanLatencyTracker _latencyTracker = ScanLatencyTracker();
  MobileScannerController? _cameraController;
  bool _cameraWasRunning = false;
  String? _lastValue;
  DateTime _lastValueAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _status = '将条码对准摄像头，或手动输入条码。';

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_isAndroid) {
      _cameraController = MobileScannerController(
        formats: const <BarcodeFormat>[
          BarcodeFormat.ean13,
          BarcodeFormat.qrCode,
        ],
        detectionSpeed: DetectionSpeed.noDuplicates,
      )..addListener(_handleCameraState);
    }
  }

  @override
  void dispose() {
    _cameraController?.removeListener(_handleCameraState);
    _cameraController?.dispose();
    _latencyTracker.clear();
    _manualController.dispose();
    super.dispose();
  }

  void _handleCameraState() {
    final controller = _cameraController;
    if (controller == null) {
      return;
    }
    final isRunning = controller.value.isRunning;
    if (isRunning && !_cameraWasRunning) {
      _latencyTracker.markPreviewReady();
    } else if (!isRunning) {
      _latencyTracker.clear();
    }
    _cameraWasRunning = isRunning;
  }

  Future<void> _recordBarcode(
    String rawValue,
    String symbology, {
    required ScanSource source,
    Duration? scanLatency,
    Duration? systemScanDuration,
  }) async {
    final value = rawValue.trim();
    if (value.isEmpty) {
      return;
    }
    final now = DateTime.now();
    if (value == _lastValue &&
        now.difference(_lastValueAt) < const Duration(seconds: 2)) {
      return;
    }
    _lastValue = value;
    _lastValueAt = now;
    final stopwatch = Stopwatch()..start();
    widget.store.appendNew(
      storeId: widget.store.meta('store_id') ?? 'spike-store',
      deviceId: widget.deviceId,
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'spike.scan',
        'value': <String, Object?>{
          'barcode': value,
          'symbology': symbology,
          'source': source.name,
        },
        'operator_id': 'spike',
      },
    );
    stopwatch.stop();
    widget.metrics.recordScan(
      scanLatency: source == ScanSource.camera ? scanLatency : null,
      systemScanDuration: source == ScanSource.ohos ? systemScanDuration : null,
      writeLatencyMicros: stopwatch.elapsedMicroseconds,
      barcode: value,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _status = '已记录：$value（写入 ${stopwatch.elapsedMilliseconds} ms）';
    });
  }

  Future<void> _invokeOhosScan() async {
    try {
      final stopwatch = Stopwatch()..start();
      final value = await scanWithOhosScanKit();
      stopwatch.stop();
      if (!mounted) {
        return;
      }
      if (value == null || value.isEmpty) {
        setState(() => _status = '鸿蒙扫码未返回条码。');
        return;
      }
      await _recordBarcode(
        value,
        'ohos_scan_kit',
        source: ScanSource.ohos,
        systemScanDuration: stopwatch.elapsed,
      );
    } on ScannerException catch (error) {
      if (mounted) {
        setState(() => _status = error.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildScannerArea(context),
        const SizedBox(height: 16),
        TextField(
          controller: _manualController,
          decoration: InputDecoration(
            labelText: '手动输入条码（兜底路径）',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: const Icon(Icons.add_circle),
              onPressed: () {
                _recordBarcode(
                  _manualController.text,
                  'manual',
                  source: ScanSource.manual,
                );
                _manualController.clear();
              },
            ),
          ),
          onSubmitted: (value) {
            _recordBarcode(value, 'manual', source: ScanSource.manual);
            _manualController.clear();
          },
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_status),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '扫码延迟口径：仅统计相机识别事件（预览就绪→识别回调）；'
          '手动输入不进入扫码延迟统计；鸿蒙系统扫码单独记录为系统扫码耗时。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildScannerArea(BuildContext context) {
    if (_isAndroid && _cameraController != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: MobileScanner(
            controller: _cameraController,
            onDetect: (capture) {
              final detectedAt = DateTime.now();
              final scanLatency = _latencyTracker.takeDetectedLatency(
                detectedAt: detectedAt,
              );
              for (final barcode in capture.barcodes) {
                final rawValue = barcode.rawValue;
                if (rawValue != null && rawValue.isNotEmpty) {
                  _recordBarcode(
                    rawValue,
                    barcode.format.name,
                    source: ScanSource.camera,
                    scanLatency: scanLatency,
                  );
                  break;
                }
              }
            },
          ),
        ),
      );
    }
    if (isOhos) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: <Widget>[
              const Icon(Icons.qr_code_scanner, size: 48),
              const SizedBox(height: 12),
              const Text('HarmonyOS NEXT：调用系统 Scan Kit'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _invokeOhosScan,
                icon: const Icon(Icons.camera_alt),
                label: const Text('开始扫码'),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            const Icon(Icons.desktop_access_disabled, size: 48),
            const SizedBox(height: 12),
            Text(
              '当前平台（${Platform.operatingSystem}）未实现摄像头扫码，'
              '请使用手动输入验证 SQLite 与局域网同步。',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
