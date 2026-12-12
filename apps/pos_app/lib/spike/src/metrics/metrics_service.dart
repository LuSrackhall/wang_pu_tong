import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FramePhase;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';

/// Collects the Phase 0 acceptance metrics while the spike app runs.
class MetricsService extends ChangeNotifier {
  MetricsService({required this.processStart}) {
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_timeToFirstFrame == null) {
        _timeToFirstFrame = DateTime.now().difference(processStart);
        notifyListeners();
      }
    });
    _memoryTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _sampleMemory(),
    );
    _sampleMemory();
  }

  final DateTime processStart;

  Duration? _timeToFirstFrame;
  final List<double> _frameIntervalsMs = <double>[];
  int? _lastRasterFinishMicros;
  int _currentMemoryBytes = 0;
  int _peakMemoryBytes = 0;
  Timer? _memoryTimer;
  final List<int> _scanLatencyMicros = <int>[];
  final List<int> _systemScanLatencyMicros = <int>[];
  final List<int> _writeLatencyMicros = <int>[];
  String? _lastBarcode;

  Duration? get timeToFirstFrame => _timeToFirstFrame;

  int get currentMemoryBytes => _currentMemoryBytes;

  int get peakMemoryBytes => _peakMemoryBytes;

  int get scanCount => _scanLatencyMicros.length;

  int get systemScanCount => _systemScanLatencyMicros.length;

  int get writeCount => _writeLatencyMicros.length;

  String? get lastBarcode => _lastBarcode;

  double? get averageFps {
    if (_frameIntervalsMs.isEmpty) {
      return null;
    }
    final total = _frameIntervalsMs.fold<double>(
      0,
      (sum, value) => sum + value,
    );
    final averageInterval = total / _frameIntervalsMs.length;
    return averageInterval <= 0 ? null : 1000 / averageInterval;
  }

  double? get p95FrameMs =>
      _frameIntervalsMs.isEmpty ? null : _percentile(_frameIntervalsMs, 95);

  int? get medianScanLatencyMicros => _median(_scanLatencyMicros);

  int? get p95ScanLatencyMicros => _percentileInt(_scanLatencyMicros, 95);

  int? get medianSystemScanDurationMicros => _median(_systemScanLatencyMicros);

  int? get p95SystemScanDurationMicros =>
      _percentileInt(_systemScanLatencyMicros, 95);

  int? get medianWriteLatencyMicros => _median(_writeLatencyMicros);

  int? get p95WriteLatencyMicros => _percentileInt(_writeLatencyMicros, 95);

  void recordScan({
    Duration? scanLatency,
    Duration? systemScanDuration,
    required int writeLatencyMicros,
    required String barcode,
  }) {
    if (scanLatency != null) {
      _scanLatencyMicros.add(scanLatency.inMicroseconds);
    }
    if (systemScanDuration != null) {
      _systemScanLatencyMicros.add(systemScanDuration.inMicroseconds);
    }
    _writeLatencyMicros.add(writeLatencyMicros);
    _lastBarcode = barcode;
    notifyListeners();
  }

  Map<String, Object?> snapshot({
    required String deviceId,
    required String deviceLabel,
    required int eventCount,
  }) {
    return <String, Object?>{
      'schema': 'wang_pu_tong.phase0.spike_metrics.v1',
      'captured_at': DateTime.now().toUtc().toIso8601String(),
      'device': <String, Object?>{
        'device_id': deviceId,
        'device_label': deviceLabel,
        'operating_system': Platform.operatingSystem,
        'operating_system_version': Platform.operatingSystemVersion,
        'hostname': Platform.localHostname,
        'processors': Platform.numberOfProcessors,
      },
      'startup': <String, Object?>{
        'time_to_first_frame_ms': _timeToFirstFrame?.inMilliseconds,
      },
      'rendering': <String, Object?>{
        'average_fps': averageFps,
        'p95_frame_ms': p95FrameMs,
        'sampled_frames': _frameIntervalsMs.length,
      },
      'memory': <String, Object?>{
        'current_rss_bytes': _currentMemoryBytes,
        'peak_rss_bytes': _peakMemoryBytes,
      },
      'scan': <String, Object?>{
        'count': scanCount,
        'median_latency_ms': _microsToMillis(medianScanLatencyMicros),
        'p95_latency_ms': _microsToMillis(p95ScanLatencyMicros),
        'last_barcode': _lastBarcode,
      },
      'system_scan': <String, Object?>{
        'count': systemScanCount,
        'median_duration_ms': _microsToMillis(medianSystemScanDurationMicros),
        'p95_duration_ms': _microsToMillis(p95SystemScanDurationMicros),
        'note': '系统扫码耗时（含系统 UI 与人工操作）',
      },
      'write': <String, Object?>{
        'count': writeCount,
        'median_latency_ms': _microsToMillis(medianWriteLatencyMicros),
        'p95_latency_ms': _microsToMillis(p95WriteLatencyMicros),
      },
      'events_total': eventCount,
    };
  }

  Future<File> exportJson({
    required String deviceId,
    required String deviceLabel,
    required int eventCount,
  }) async {
    final directory = await getApplicationSupportDirectory();
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '')
        .replaceAll('.', '');
    final file = File('${directory.path}/spike_metrics_$stamp.json');
    final encoder = const JsonEncoder.withIndent('  ');
    await file.writeAsString(
      encoder.convert(
        snapshot(
          deviceId: deviceId,
          deviceLabel: deviceLabel,
          eventCount: eventCount,
        ),
      ),
    );
    return file;
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final rasterFinishMicros = timing.timestampInMicroseconds(
        FramePhase.rasterFinish,
      );
      if (_lastRasterFinishMicros != null) {
        final intervalMs =
            (rasterFinishMicros - _lastRasterFinishMicros!) / 1000;
        if (intervalMs > 0 && intervalMs < 1000) {
          _frameIntervalsMs.add(intervalMs);
        }
      }
      _lastRasterFinishMicros = rasterFinishMicros;
    }
    while (_frameIntervalsMs.length > 240) {
      _frameIntervalsMs.removeAt(0);
    }
    if (timings.isNotEmpty) {
      notifyListeners();
    }
  }

  void _sampleMemory() {
    try {
      final rss = ProcessInfo.currentRss;
      _currentMemoryBytes = rss;
      if (rss > _peakMemoryBytes) {
        _peakMemoryBytes = rss;
      }
    } on Object {
      // Memory information is not available on every platform.
    }
  }

  static double? _percentile(List<double> values, num percentile) {
    if (values.isEmpty) {
      return null;
    }
    final sorted = List<double>.of(values)..sort();
    final index = ((sorted.length - 1) * percentile / 100).round();
    return sorted[index];
  }

  static int? _percentileInt(List<int> values, num percentile) {
    if (values.isEmpty) {
      return null;
    }
    final sorted = List<int>.of(values)..sort();
    final index = ((sorted.length - 1) * percentile / 100).round();
    return sorted[index];
  }

  static int? _median(List<int> values) {
    if (values.isEmpty) {
      return null;
    }
    final sorted = List<int>.of(values)..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) {
      return sorted[middle];
    }
    return (sorted[middle - 1] + sorted[middle]) ~/ 2;
  }

  static double? _microsToMillis(int? micros) =>
      micros == null ? null : micros / 1000;

  @override
  void dispose() {
    _memoryTimer?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    super.dispose();
  }
}
