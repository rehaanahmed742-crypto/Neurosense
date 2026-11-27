import 'dart:collection';

/// Fixed-length temporal sequence window and corresponding frame validity mask.
class TemporalSequenceResult {
  TemporalSequenceResult({
    required List<List<double>> frames,
    required List<double> mask,
  })  : frames = List<List<double>>.unmodifiable(
          frames.map(List<double>.unmodifiable),
        ),
        mask = List<double>.unmodifiable(mask);

  /// Sequence of `maxFrames` feature vectors (left-padded with zero vectors).
  final List<List<double>> frames;

  /// Per-frame validity mask (`1.0` when `hasHands` is true, `0.0` for
  /// padded or no-hand frames).
  final List<double> mask;

  int get length => frames.length;

  int get validFrameCount {
    var count = 0;
    for (final value in mask) {
      if (value > 0.0) count++;
    }
    return count;
  }

  bool get hasValidFrames => validFrameCount > 0;

  /// Flattens the `[maxFrames, featureDim]` matrix in row-major order.
  List<double> flatten() => [
        for (final frame in frames) ...frame,
      ];
}

class _TemporalFrameEntry {
  const _TemporalFrameEntry({
    required this.features,
    required this.timestampMs,
    required this.hasHands,
  });

  final List<double> features;
  final int timestampMs;
  final bool hasHands;
}

/// Bounded ring buffer accumulating timestamped bimanual feature frames into
/// a fixed-length temporal sequence for dynamic ISL inference.
class TemporalLandmarkBuffer {
  TemporalLandmarkBuffer({
    this.maxFrames = defaultMaxFrames,
    this.featureDim = defaultFeatureDim,
    this.maxStaleMs = defaultMaxStaleMs,
  }) {
    if (maxFrames <= 0) {
      throw ArgumentError.value(maxFrames, 'maxFrames', 'Must be positive');
    }
    if (featureDim <= 0) {
      throw ArgumentError.value(featureDim, 'featureDim', 'Must be positive');
    }
    if (maxStaleMs < 0) {
      throw ArgumentError.value(
        maxStaleMs,
        'maxStaleMs',
        'Must be non-negative',
      );
    }
  }

  static const int defaultMaxFrames = 30;
  static const int defaultFeatureDim = 93;
  static const int defaultMaxStaleMs = 1000;

  final int maxFrames;
  final int featureDim;
  final int maxStaleMs;

  final ListQueue<_TemporalFrameEntry> _entries =
      ListQueue<_TemporalFrameEntry>();
  int? _lastTimestampMs;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;
  int get length => _entries.length;
  bool get hasValidWindow =>
      !_cancelled && _entries.any((entry) => entry.hasHands);

  /// Pushes a single frame into the buffer.
  ///
  /// Returns `false` (and leaves the buffer unchanged) when the buffer is
  /// cancelled, [features] has wrong length or non-finite values,
  /// [timestampMs] is negative or not strictly increasing, or the frame is
  /// older than [maxStaleMs] relative to [nowMs].
  bool push({
    required List<double> features,
    required int timestampMs,
    required bool hasHands,
    int? nowMs,
  }) {
    if (_cancelled) return false;
    if (features.length != featureDim) return false;
    if (timestampMs < 0) return false;
    if (_lastTimestampMs != null && timestampMs <= _lastTimestampMs!) {
      return false;
    }
    if (nowMs != null && (nowMs - timestampMs) > maxStaleMs) {
      return false;
    }
    for (final value in features) {
      if (!value.isFinite) return false;
    }

    _lastTimestampMs = timestampMs;
    _entries.addLast(
      _TemporalFrameEntry(
        features: List<double>.unmodifiable(features),
        timestampMs: timestampMs,
        hasHands: hasHands,
      ),
    );
    while (_entries.length > maxFrames) {
      _entries.removeFirst();
    }
    return true;
  }

  /// Returns an exact-length [maxFrames] sequence, left-padded with zero frames
  /// and `0.0` mask entries when fewer than [maxFrames] frames are buffered, or
  /// the tail [maxFrames] frames otherwise.
  TemporalSequenceResult sequence() {
    final padCount = maxFrames - _entries.length;
    final zeroFrame = List<double>.filled(featureDim, 0.0);
    final frames = <List<double>>[];
    final mask = <double>[];

    for (var i = 0; i < padCount; i++) {
      frames.add(zeroFrame);
      mask.add(0.0);
    }
    for (final entry in _entries) {
      frames.add(entry.features);
      mask.add(entry.hasHands ? 1.0 : 0.0);
    }

    return TemporalSequenceResult(frames: frames, mask: mask);
  }

  /// Clears buffered frames and timestamp monotonicity state.
  void reset() {
    _entries.clear();
    _lastTimestampMs = null;
  }

  /// Permanently cancels and clears the buffer, rejecting all future pushes.
  void cancel() {
    _cancelled = true;
    reset();
  }
}
