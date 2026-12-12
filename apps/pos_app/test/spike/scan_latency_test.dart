import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/spike/src/metrics/metrics_service.dart';
import 'package:pos_app/spike/src/metrics/scan_latency_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ScanLatencyTracker measures preview-ready to detection once', () {
    var now = DateTime.utc(2026, 1, 1, 12);
    final tracker = ScanLatencyTracker(clock: () => now);

    expect(tracker.takeDetectedLatency(), isNull);

    tracker.markPreviewReady();
    now = now.add(const Duration(milliseconds: 120));
    expect(tracker.takeDetectedLatency(), const Duration(milliseconds: 120));
    expect(tracker.takeDetectedLatency(), isNull);
  });

  test('manual input never enters scan latency statistics', () {
    final metrics = MetricsService(processStart: DateTime.now());
    addTearDown(metrics.dispose);

    metrics.recordScan(
      scanLatency: null,
      writeLatencyMicros: 2000,
      barcode: '6901234567890',
    );

    expect(metrics.scanCount, 0);
    expect(metrics.medianScanLatencyMicros, isNull);
    expect(metrics.writeCount, 1);
    final snapshot = metrics.snapshot(
      deviceId: 'device-a',
      deviceLabel: 'test-device',
      eventCount: 0,
    );
    expect((snapshot['scan']! as Map<String, Object?>)['count'], 0);
  });

  test('system scan duration is tracked separately', () {
    final metrics = MetricsService(processStart: DateTime.now());
    addTearDown(metrics.dispose);

    metrics.recordScan(
      scanLatency: null,
      systemScanDuration: const Duration(milliseconds: 800),
      writeLatencyMicros: 1200,
      barcode: 'ohos-barcode',
    );

    expect(metrics.systemScanCount, 1);
    expect(metrics.scanCount, 0);
    expect(metrics.medianSystemScanDurationMicros, 800000);
    final snapshot = metrics.snapshot(
      deviceId: 'device-a',
      deviceLabel: 'test-device',
      eventCount: 0,
    );
    final systemScan = snapshot['system_scan']! as Map<String, Object?>;
    expect(systemScan['count'], 1);
    expect(systemScan['median_duration_ms'], 800.0);
    expect(systemScan['p95_duration_ms'], 800.0);
    expect(systemScan['note'], '系统扫码耗时（含系统 UI 与人工操作）');
    expect((snapshot['scan']! as Map<String, Object?>)['count'], 0);
  });
}
