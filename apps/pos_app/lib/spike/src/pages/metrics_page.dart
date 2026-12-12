import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../metrics/metrics_service.dart';
import '../widgets/metric_tile.dart';

class MetricsPage extends StatefulWidget {
  const MetricsPage({
    super.key,
    required this.store,
    required this.deviceId,
    required this.metrics,
  });

  final SqliteEventStore store;
  final String deviceId;
  final MetricsService metrics;

  @override
  State<MetricsPage> createState() => _MetricsPageState();
}

class _MetricsPageState extends State<MetricsPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();
  late final TextEditingController _labelController = TextEditingController(
    text: widget.store.meta('device_label') ?? Platform.localHostname,
  );
  Timer? _soakTimer;
  Timer? _soakLimitTimer;
  Timer? _eventCountTimer;
  int _soakCount = 0;
  int _eventCount = 0;
  DateTime? _soakStartedAt;
  String _exportPath = '';

  @override
  void initState() {
    super.initState();
    _eventCount = widget.store.count();
    _eventCountTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final count = widget.store.count();
      if (mounted && count != _eventCount) {
        setState(() => _eventCount = count);
      }
    });
  }

  @override
  void dispose() {
    _soakTimer?.cancel();
    _soakLimitTimer?.cancel();
    _eventCountTimer?.cancel();
    _animationController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _exportMetrics() async {
    final file = await widget.metrics.exportJson(
      deviceId: widget.deviceId,
      deviceLabel: _labelController.text.trim(),
      eventCount: widget.store.count(),
    );
    if (!mounted) {
      return;
    }
    setState(() => _exportPath = file.path);
  }

  Future<void> _copyMetrics() async {
    final payload = const JsonEncoder.withIndent('  ').convert(
      widget.metrics.snapshot(
        deviceId: widget.deviceId,
        deviceLabel: _labelController.text.trim(),
        eventCount: widget.store.count(),
      ),
    );
    await Clipboard.setData(ClipboardData(text: payload));
  }

  void _saveLabel() {
    widget.store.setMeta('device_label', _labelController.text.trim());
  }

  void _toggleSoak() {
    if (_soakTimer != null) {
      _stopSoak();
      return;
    }
    _soakCount = 0;
    _soakStartedAt = DateTime.now();
    _soakTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      widget.store.appendNew(
        storeId: widget.store.meta('store_id') ?? 'spike-store',
        deviceId: widget.deviceId,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'spike.soak',
          'value': <String, Object?>{
            'index': _soakCount,
            'device_label': _labelController.text.trim(),
          },
          'operator_id': 'spike',
        },
      );
      if (mounted) {
        setState(() => _soakCount++);
      }
    });
    _soakLimitTimer = Timer(const Duration(hours: 2), _stopSoak);
    setState(() {});
  }

  void _stopSoak() {
    _soakTimer?.cancel();
    _soakTimer = null;
    _soakLimitTimer?.cancel();
    _soakLimitTimer = null;
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.metrics,
      builder: (context, _) {
        final metrics = widget.metrics;
        final eventCount = _eventCount;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _FpsProbe(animation: _animationController),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                MetricTile(
                  label: '首帧时间（进程启动→首帧）',
                  value: metrics.timeToFirstFrame == null
                      ? '—'
                      : '${metrics.timeToFirstFrame!.inMilliseconds} ms',
                  hint: '目标 ≤ 2000 ms',
                ),
                MetricTile(
                  label: '平均 FPS（动画探针）',
                  value: metrics.averageFps == null
                      ? '—'
                      : metrics.averageFps!.toStringAsFixed(1),
                  hint: '目标 ≥ 58 fps',
                ),
                MetricTile(
                  label: '帧时间 P95',
                  value: metrics.p95FrameMs == null
                      ? '—'
                      : '${metrics.p95FrameMs!.toStringAsFixed(1)} ms',
                ),
                MetricTile(
                  label: '内存当前 / 峰值',
                  value: _formatBytesPair(
                    metrics.currentMemoryBytes,
                    metrics.peakMemoryBytes,
                  ),
                  hint: '目标峰值 ≤ 200 MB',
                ),
                MetricTile(label: '扫码次数', value: '${metrics.scanCount}'),
                MetricTile(
                  label: '扫码延迟 中位 / P95',
                  value: _formatMillisPair(
                    metrics.medianScanLatencyMicros,
                    metrics.p95ScanLatencyMicros,
                  ),
                  hint: '目标中位 ≤ 300 ms',
                ),
                MetricTile(
                  label: '写入延迟 中位 / P95',
                  value: _formatMillisPair(
                    metrics.medianWriteLatencyMicros,
                    metrics.p95WriteLatencyMicros,
                  ),
                  hint: '目标单事件 ≤ 50 ms',
                ),
                MetricTile(label: '本地事件总数', value: '$eventCount'),
              ],
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '设备信息（写入导出 JSON）',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _labelController,
                      decoration: const InputDecoration(
                        labelText: '设备型号标签（含系统版本/Flutter-OH 版本）',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _saveLabel(),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '系统：${Platform.operatingSystem} '
                      '${Platform.operatingSystemVersion}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      onPressed: _saveLabel,
                      child: const Text('保存设备标签'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '连续操作浸泡（2 小时）',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _soakTimer == null
                          ? '未运行。每 500 ms 自动写入一条事件并持续采样内存。'
                          : '运行中：已写入 $_soakCount 条，开始于 '
                                '${_soakStartedAt?.toLocal().toIso8601String().substring(11, 19)}。',
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _toggleSoak,
                      icon: Icon(
                        _soakTimer == null ? Icons.play_arrow : Icons.stop,
                      ),
                      label: Text(_soakTimer == null ? '开始浸泡' : '停止浸泡'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                FilledButton.icon(
                  onPressed: _exportMetrics,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('导出指标 JSON'),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _copyMetrics,
                  icon: const Icon(Icons.copy),
                  label: const Text('复制指标 JSON'),
                ),
              ],
            ),
            if (_exportPath.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              SelectableText(
                '已导出：$_exportPath',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              '包体指标需在构建机执行：'
              'Android `flutter build apk --release --split-per-abi` 后查看 APK 大小；'
              '鸿蒙 `flutter build hap --release` 后查看 HAP 大小，并记录到 '
              'docs/spikes/phase0-flutter-oh.md 的实测数据表。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }

  static String _formatBytesPair(int current, int peak) {
    if (current == 0 && peak == 0) {
      return '—';
    }
    return '${_formatBytes(current)} / ${_formatBytes(peak)}';
  }

  static String _formatBytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  static String _formatMillisPair(int? medianMicros, int? p95Micros) {
    if (medianMicros == null && p95Micros == null) {
      return '—';
    }
    final median = medianMicros == null
        ? '—'
        : '${(medianMicros / 1000).toStringAsFixed(1)} ms';
    final p95 = p95Micros == null
        ? '—'
        : '${(p95Micros / 1000).toStringAsFixed(1)} ms';
    return '$median / $p95';
  }
}

/// A continuously animating strip that gives the frame timings callback
/// something to measure.
class _FpsProbe extends StatelessWidget {
  const _FpsProbe({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Container(
        height: 72,
        padding: const EdgeInsets.all(12),
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            return Stack(
              children: <Widget>[
                Align(
                  alignment: Alignment(-1 + 2 * animation.value, 0),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
