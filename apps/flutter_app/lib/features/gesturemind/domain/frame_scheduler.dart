import 'package:flutter/foundation.dart';

/// Immutable snapshot of measured GestureMind pipeline timing and queue health.
@immutable
class GestureMindPerformanceSnapshot {
  const GestureMindPerformanceSnapshot({
    this.cameraInitMs = 0,
    this.modelLoadMs = 0,
    this.framesReceived = 0,
    this.framesDispatched = 0,
    this.framesDroppedBusy = 0,
    this.framesDroppedThrottled = 0,
    this.framesDroppedStale = 0,
    this.framesRejected = 0,
    this.lastConversionMs = 0,
    this.lastInferenceMs = 0,
    this.emaInferenceMs = 0,
    this.lastFeatureMs = 0,
    this.targetIntervalMs = 45,
    this.inFlight = false,
  });

  final int cameraInitMs;
  final int modelLoadMs;
  final int framesReceived;
  final int framesDispatched;
  final int framesDroppedBusy;
  final int framesDroppedThrottled;
  final int framesDroppedStale;
  final int framesRejected;
  final double lastConversionMs;
  final double lastInferenceMs;
  final double emaInferenceMs;
  final double lastFeatureMs;
  final int targetIntervalMs;
  final bool inFlight;

  int get totalDropped =>
      framesDroppedBusy + framesDroppedThrottled + framesDroppedStale;

  GestureMindPerformanceSnapshot copyWith({
    int? cameraInitMs,
    int? modelLoadMs,
    int? framesReceived,
    int? framesDispatched,
    int? framesDroppedBusy,
    int? framesDroppedThrottled,
    int? framesDroppedStale,
    int? framesRejected,
    double? lastConversionMs,
    double? lastInferenceMs,
    double? emaInferenceMs,
    double? lastFeatureMs,
    int? targetIntervalMs,
    bool? inFlight,
  }) {
    return GestureMindPerformanceSnapshot(
      cameraInitMs: cameraInitMs ?? this.cameraInitMs,
      modelLoadMs: modelLoadMs ?? this.modelLoadMs,
      framesReceived: framesReceived ?? this.framesReceived,
      framesDispatched: framesDispatched ?? this.framesDispatched,
      framesDroppedBusy: framesDroppedBusy ?? this.framesDroppedBusy,
      framesDroppedThrottled:
          framesDroppedThrottled ?? this.framesDroppedThrottled,
      framesDroppedStale: framesDroppedStale ?? this.framesDroppedStale,
      framesRejected: framesRejected ?? this.framesRejected,
      lastConversionMs: lastConversionMs ?? this.lastConversionMs,
      lastInferenceMs: lastInferenceMs ?? this.lastInferenceMs,
      emaInferenceMs: emaInferenceMs ?? this.emaInferenceMs,
      lastFeatureMs: lastFeatureMs ?? this.lastFeatureMs,
      targetIntervalMs: targetIntervalMs ?? this.targetIntervalMs,
      inFlight: inFlight ?? this.inFlight,
    );
  }
}

/// Decision returned by [LatestFrameScheduler.shouldDispatchFrame].
enum FrameDispatchDecision {
  dispatchNow,
  dropBusy,
  dropThrottled,
}

/// Bounded latest-frame adaptive inference scheduler.
///
/// Guarantees:
/// - At most 1 inference request in flight (`maxInFlight = 1`) unless a stall
///   timeout expires (`stallTimeout`), preventing unbounded queues and native
///   backpressure buildup.
/// - Zero frame conversion work on dropped frames when busy or throttled.
/// - Adaptive dispatch interval scaled from measured native inference latency
///   so slower devices maintain smooth camera preview responsiveness.
/// - Strict monotonic timestamp checking and stale-result rejection.
class LatestFrameScheduler {
  LatestFrameScheduler({
    this.minInterval = const Duration(milliseconds: 45),
    this.maxInterval = const Duration(milliseconds: 220),
    this.stallTimeout = const Duration(milliseconds: 1500),
    this.maxStaleAge = const Duration(milliseconds: 500),
  });

  final Duration minInterval;
  final Duration maxInterval;
  final Duration stallTimeout;
  final Duration maxStaleAge;

  bool _inFlight = false;
  int? _inFlightTimestampMs;
  DateTime? _inFlightDispatchedAt;
  DateTime? _lastDispatchedAt;
  int _lastDispatchedTimestampMs = -1;
  int _lastCompletedTimestampMs = -1;
  double _emaInferenceMs = 0.0;
  Duration _adaptiveInterval = const Duration(milliseconds: 45);

  int framesReceived = 0;
  int framesDispatched = 0;
  int framesDroppedBusy = 0;
  int framesDroppedThrottled = 0;
  int framesDroppedStale = 0;
  int framesRejected = 0;
  double lastConversionMs = 0.0;
  double lastInferenceMs = 0.0;
  double lastFeatureMs = 0.0;
  int cameraInitMs = 0;
  int modelLoadMs = 0;

  bool get inFlight => _inFlight;
  int get targetIntervalMs => _adaptiveInterval.inMilliseconds;
  double get emaInferenceMs => _emaInferenceMs;

  /// Evaluates whether an incoming camera frame at [now] should be converted
  /// and dispatched immediately, or dropped without paying conversion cost.
  FrameDispatchDecision evaluateIncoming(DateTime now) {
    framesReceived++;

    if (_inFlight) {
      final dispatchedAt = _inFlightDispatchedAt;
      if (dispatchedAt != null && now.difference(dispatchedAt) >= stallTimeout) {
        // Native callback stalled; recover cleanly so pipeline never freezes.
        _inFlight = false;
        _inFlightTimestampMs = null;
        _inFlightDispatchedAt = null;
        framesDroppedStale++;
      } else {
        framesDroppedBusy++;
        return FrameDispatchDecision.dropBusy;
      }
    }

    final lastAt = _lastDispatchedAt;
    if (lastAt != null && now.difference(lastAt) < _adaptiveInterval) {
      framesDroppedThrottled++;
      return FrameDispatchDecision.dropThrottled;
    }

    return FrameDispatchDecision.dispatchNow;
  }

  /// Marks a frame with [timestampMs] as dispatched at [now].
  void markDispatched({
    required int timestampMs,
    required DateTime now,
    double conversionMs = 0.0,
  }) {
    _inFlight = true;
    _inFlightTimestampMs = timestampMs;
    _inFlightDispatchedAt = now;
    _lastDispatchedAt = now;
    _lastDispatchedTimestampMs = timestampMs;
    lastConversionMs = conversionMs;
    framesDispatched++;
  }

  /// Records a failed conversion/dispatch before native execution started.
  void markDispatchFailed() {
    _inFlight = false;
    _inFlightTimestampMs = null;
    _inFlightDispatchedAt = null;
    framesRejected++;
  }

  /// Validates and completes a native inference result for [timestampMs].
  ///
  /// Returns `false` if the result is out-of-order or stale and should be
  /// discarded by the caller.
  bool completeResult({
    required int? timestampMs,
    required DateTime now,
    double featureMs = 0.0,
  }) {
    lastFeatureMs = featureMs;

    if (timestampMs != null) {
      if (timestampMs <= _lastCompletedTimestampMs) {
        framesDroppedStale++;
        return false;
      }
      if (_inFlightTimestampMs != null && timestampMs < _inFlightTimestampMs!) {
        framesDroppedStale++;
        return false;
      }
      _lastCompletedTimestampMs = timestampMs;
    }

    final dispatchedAt = _inFlightDispatchedAt;
    if (dispatchedAt != null &&
        (_inFlightTimestampMs == null ||
            timestampMs == null ||
            timestampMs >= _inFlightTimestampMs!)) {
      final latencyMs =
          now.difference(dispatchedAt).inMicroseconds / 1000.0;
      if (latencyMs >= 0 && latencyMs < 10000) {
        lastInferenceMs = latencyMs;
        _emaInferenceMs = _emaInferenceMs == 0.0
            ? latencyMs
            : (_emaInferenceMs * 0.75 + latencyMs * 0.25);
        _updateAdaptiveInterval();
      }
      _inFlight = false;
      _inFlightTimestampMs = null;
      _inFlightDispatchedAt = null;
    } else if (timestampMs == null) {
      _inFlight = false;
      _inFlightTimestampMs = null;
      _inFlightDispatchedAt = null;
    }

    if (dispatchedAt != null &&
        now.difference(dispatchedAt) > maxStaleAge &&
        _inFlightTimestampMs == null) {
      // Allow result but note age; already completed above.
    }

    return true;
  }

  /// Clears in-flight lock on native error so subsequent frames can recover.
  void clearInFlightOnError() {
    _inFlight = false;
    _inFlightTimestampMs = null;
    _inFlightDispatchedAt = null;
  }

  /// Generates a strictly increasing millisecond timestamp from [candidateMs].
  int nextMonotonicTimestamp(int candidateMs) {
    final next = candidateMs <= _lastDispatchedTimestampMs
        ? _lastDispatchedTimestampMs + 1
        : candidateMs;
    _lastDispatchedTimestampMs = next;
    return next;
  }

  void _updateAdaptiveInterval() {
    // Target ~85% of EMA latency + small headroom so UI and camera preview keep
    // breathing room on mid/low-end phones while running fast on capable ones.
    final desiredMs = (_emaInferenceMs * 0.9 + 12.0)
        .round()
        .clamp(minInterval.inMilliseconds, maxInterval.inMilliseconds);
    _adaptiveInterval = Duration(milliseconds: desiredMs);
  }

  void resetSession({bool preserveInitTimings = true}) {
    _inFlight = false;
    _inFlightTimestampMs = null;
    _inFlightDispatchedAt = null;
    _lastDispatchedAt = null;
    _lastDispatchedTimestampMs = -1;
    _lastCompletedTimestampMs = -1;
    _emaInferenceMs = 0.0;
    _adaptiveInterval = minInterval;
    framesReceived = 0;
    framesDispatched = 0;
    framesDroppedBusy = 0;
    framesDroppedThrottled = 0;
    framesDroppedStale = 0;
    framesRejected = 0;
    lastConversionMs = 0.0;
    lastInferenceMs = 0.0;
    lastFeatureMs = 0.0;
    if (!preserveInitTimings) {
      cameraInitMs = 0;
      modelLoadMs = 0;
    }
  }

  GestureMindPerformanceSnapshot snapshot() {
    return GestureMindPerformanceSnapshot(
      cameraInitMs: cameraInitMs,
      modelLoadMs: modelLoadMs,
      framesReceived: framesReceived,
      framesDispatched: framesDispatched,
      framesDroppedBusy: framesDroppedBusy,
      framesDroppedThrottled: framesDroppedThrottled,
      framesDroppedStale: framesDroppedStale,
      framesRejected: framesRejected,
      lastConversionMs: lastConversionMs,
      lastInferenceMs: lastInferenceMs,
      emaInferenceMs: emaInferenceMs,
      lastFeatureMs: lastFeatureMs,
      targetIntervalMs: targetIntervalMs,
      inFlight: _inFlight,
    );
  }
}
