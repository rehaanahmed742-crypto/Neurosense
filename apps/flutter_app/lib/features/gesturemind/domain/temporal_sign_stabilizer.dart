import 'dart:collection';

import '../../../core/inference/mlp_engine.dart';

/// Output of a single frame update in [TemporalSignStabilizer].
class StabilizedSignResult {
  const StabilizedSignResult({
    required this.rawLabel,
    required this.confirmedLabel,
    required this.newlyConfirmed,
    required this.isDuplicate,
    required this.consensusCount,
    required this.consecutiveNoSignCount,
    required this.averageConfidence,
  });

  /// Normalized input label for the current frame, or `null` for no-sign/unknown.
  final String? rawLabel;

  /// Label currently holding >= `requiredConsensus` votes in the sliding window.
  final String? confirmedLabel;

  /// True only on the transition where [confirmedLabel] is newly emitted and not
  /// suppressed as a duplicate of the previous confirmed sign.
  final bool newlyConfirmed;

  /// True when [confirmedLabel] meets consensus but matches the already-emitted
  /// sign before a sign change or no-sign reset occurred.
  final bool isDuplicate;

  /// Number of votes for [confirmedLabel] (or top candidate) in the window.
  final int consensusCount;

  /// Count of consecutive no-sign / unknown frames observed up to this update.
  final int consecutiveNoSignCount;

  /// Mean confidence across frames supporting [confirmedLabel] in the window.
  final double averageConfidence;
}

class _SignWindowSample {
  const _SignWindowSample({required this.label, required this.confidence});

  final String? label;
  final double confidence;
}

/// Sliding-window stabilizer for live sign recognition.
///
/// Smooths frame-level predictions over [windowSize] frames, requires
/// [requiredConsensus] matching frames to confirm a sign, suppresses duplicate
/// re-emissions of the same sign until either a different sign reaches
/// consensus or [noSignResetCount] consecutive no-sign/unknown frames occur,
/// and clears all state on [reset] to prevent stale inference leaks.
class TemporalSignStabilizer {
  TemporalSignStabilizer({
    this.windowSize = 5,
    this.requiredConsensus = 3,
    this.noSignResetCount = 3,
  }) {
    if (windowSize <= 0) {
      throw ArgumentError.value(windowSize, 'windowSize', 'Must be positive');
    }
    if (requiredConsensus <= 0 || requiredConsensus > windowSize) {
      throw ArgumentError.value(
        requiredConsensus,
        'requiredConsensus',
        'Must be between 1 and windowSize ($windowSize)',
      );
    }
    if (noSignResetCount <= 0) {
      throw ArgumentError.value(
        noSignResetCount,
        'noSignResetCount',
        'Must be positive',
      );
    }
  }

  final int windowSize;
  final int requiredConsensus;
  final int noSignResetCount;

  final ListQueue<_SignWindowSample> _window = ListQueue<_SignWindowSample>();
  int _consecutiveNoSign = 0;
  String? _lastEmittedLabel;

  String? get lastEmittedLabel => _lastEmittedLabel;
  int get windowLength => _window.length;
  int get consecutiveNoSignCount => _consecutiveNoSign;

  /// Feeds a [GesturePrediction] into the stabilizer, treating `null` or
  /// `prediction.unknown` as a no-sign frame.
  StabilizedSignResult observePrediction(GesturePrediction? prediction) {
    if (prediction == null || prediction.unknown) {
      return observe(label: null, confidence: prediction?.confidence ?? 0.0);
    }
    return observe(label: prediction.label, confidence: prediction.confidence);
  }

  /// Feeds a single frame's raw [label] (or `null` / `'unknown'` for no sign)
  /// and [confidence] into the sliding window.
  StabilizedSignResult observe({
    String? label,
    double confidence = 0.0,
  }) {
    final trimmed = label?.trim();
    final normalized =
        (trimmed == null || trimmed.isEmpty || trimmed == 'unknown')
            ? null
            : trimmed;
    final safeConfidence =
        confidence.isFinite ? confidence.clamp(0.0, 1.0).toDouble() : 0.0;

    _window.addLast(
      _SignWindowSample(label: normalized, confidence: safeConfidence),
    );
    while (_window.length > windowSize) {
      _window.removeFirst();
    }

    if (normalized == null) {
      _consecutiveNoSign++;
      if (_consecutiveNoSign >= noSignResetCount) {
        _lastEmittedLabel = null;
        _window.clear();
        return StabilizedSignResult(
          rawLabel: null,
          confirmedLabel: null,
          newlyConfirmed: false,
          isDuplicate: false,
          consensusCount: 0,
          consecutiveNoSignCount: _consecutiveNoSign,
          averageConfidence: 0.0,
        );
      }
      final consensus = _evaluateConsensus(preferLabel: null);
      return StabilizedSignResult(
        rawLabel: null,
        confirmedLabel: consensus.label,
        newlyConfirmed: false,
        isDuplicate: consensus.label != null && consensus.label == _lastEmittedLabel,
        consensusCount: consensus.count,
        consecutiveNoSignCount: _consecutiveNoSign,
        averageConfidence: consensus.averageConfidence,
      );
    }

    _consecutiveNoSign = 0;
    final consensus = _evaluateConsensus(preferLabel: normalized);
    final confirmed = consensus.label;
    if (confirmed == null) {
      return StabilizedSignResult(
        rawLabel: normalized,
        confirmedLabel: null,
        newlyConfirmed: false,
        isDuplicate: false,
        consensusCount: consensus.topCount,
        consecutiveNoSignCount: 0,
        averageConfidence: 0.0,
      );
    }

    final isNew = _lastEmittedLabel != confirmed;
    if (isNew) {
      _lastEmittedLabel = confirmed;
    }
    return StabilizedSignResult(
      rawLabel: normalized,
      confirmedLabel: confirmed,
      newlyConfirmed: isNew,
      isDuplicate: !isNew,
      consensusCount: consensus.count,
      consecutiveNoSignCount: 0,
      averageConfidence: consensus.averageConfidence,
    );
  }

  ({String? label, int count, int topCount, double averageConfidence})
      _evaluateConsensus({required String? preferLabel}) {
    final counts = <String, int>{};
    final confSums = <String, double>{};
    for (final sample in _window) {
      final key = sample.label;
      if (key == null) continue;
      counts[key] = (counts[key] ?? 0) + 1;
      confSums[key] = (confSums[key] ?? 0.0) + sample.confidence;
    }
    if (counts.isEmpty) {
      return (label: null, count: 0, topCount: 0, averageConfidence: 0.0);
    }

    String? bestLabel;
    var bestCount = 0;
    for (final entry in counts.entries) {
      if (entry.value > bestCount ||
          (entry.value == bestCount && entry.key == preferLabel)) {
        bestLabel = entry.key;
        bestCount = entry.value;
      }
    }

    if (bestLabel == null || bestCount < requiredConsensus) {
      return (
        label: null,
        count: 0,
        topCount: bestCount,
        averageConfidence: 0.0,
      );
    }

    return (
      label: bestLabel,
      count: bestCount,
      topCount: bestCount,
      averageConfidence: confSums[bestLabel]! / bestCount,
    );
  }

  /// Clears sliding-window state, no-sign counter, and duplicate suppression.
  void reset() {
    _window.clear();
    _consecutiveNoSign = 0;
    _lastEmittedLabel = null;
  }
}
