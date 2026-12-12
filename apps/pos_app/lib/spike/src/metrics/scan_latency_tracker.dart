/// Measures camera scan latency from preview readiness to detection.
///
/// The baseline is armed when the camera preview starts running and consumed
/// once by the next detection, so time spent aiming between scans is not
/// counted as recognition latency.
class ScanLatencyTracker {
  ScanLatencyTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  DateTime? _previewReadyAt;

  bool get isArmed => _previewReadyAt != null;

  void markPreviewReady() {
    _previewReadyAt = _clock();
  }

  void clear() {
    _previewReadyAt = null;
  }

  /// Returns preview-ready → [detectedAt] latency and clears the baseline.
  ///
  /// Returns null when the preview was not marked ready (for example after a
  /// controller restart), meaning no trustworthy camera latency is available.
  Duration? takeDetectedLatency({DateTime? detectedAt}) {
    final readyAt = _previewReadyAt;
    if (readyAt == null) {
      return null;
    }
    _previewReadyAt = null;
    return (detectedAt ?? _clock()).difference(readyAt);
  }
}
