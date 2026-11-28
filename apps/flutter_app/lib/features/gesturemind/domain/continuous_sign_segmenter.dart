import 'package:flutter/foundation.dart';

/// Immutable recognition candidate tying displayed label, confirmation button,
/// confidence, and capture session together so UI and confirmation never disagree.
@immutable
class SignCandidate {
  const SignCandidate({
    required this.id,
    required this.label,
    required this.formattedLabel,
    required this.confidence,
    required this.timestampMs,
    required this.modeName,
    required this.taskModeName,
    required this.sessionGeneration,
  });

  final int id;
  final String label;
  final String formattedLabel;
  final double confidence;
  final int timestampMs;
  final String modeName;
  final String taskModeName;
  final int sessionGeneration;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SignCandidate &&
            other.id == id &&
            other.label == label &&
            other.formattedLabel == formattedLabel &&
            other.confidence == confidence &&
            other.timestampMs == timestampMs &&
            other.modeName == modeName &&
            other.taskModeName == taskModeName &&
            other.sessionGeneration == sessionGeneration);
  }

  @override
  int get hashCode => Object.hash(
        id,
        label,
        formattedLabel,
        confidence,
        timestampMs,
        modeName,
        taskModeName,
        sessionGeneration,
      );
}

/// Lifecycle phase of continuous sign segmentation.
enum ContinuousSigningPhase {
  idle,
  signingStarted,
  signingInProgress,
  partialRecognition,
  utteranceBoundary,
  finalizedUtterance,
  uncertain,
}

/// Snapshot produced by [ContinuousSignSegmenter.observeFrame].
@immutable
class ContinuousSegmentSnapshot {
  const ContinuousSegmentSnapshot({
    required this.phase,
    required this.activeTokens,
    required this.finalizedTokens,
    required this.utteranceId,
    required this.motionEnergy,
    required this.uncertainCount,
    required this.startedAtMs,
    required this.lastUpdatedAtMs,
    this.didFinalize = false,
  });

  final ContinuousSigningPhase phase;
  final List<String> activeTokens;
  final List<String> finalizedTokens;
  final int utteranceId;
  final double motionEnergy;
  final int uncertainCount;
  final int? startedAtMs;
  final int? lastUpdatedAtMs;
  final bool didFinalize;

  bool get hasTokens => activeTokens.isNotEmpty;
}

/// Motion-aware + CTC-style blank-aware continuous sign sequence segmenter.
///
/// Prevents treating every frame as a new sign, preserves intentional repeated
/// signs when separated by a blank/transition, tracks active vs pause
/// boundaries using real timestamps, supports both token-driven experimental
/// mode and end-to-end neural sequence mode (`sequenceMode: true`), and
/// supports manual [finishUtterance].
class ContinuousSignSegmenter {
  ContinuousSignSegmenter({
    this.motionOnsetThreshold = 0.018,
    this.pauseBoundaryMs = 850,
    this.maxUtteranceMs = 12000,
    this.minActiveFramesForAutoFinalize = 3,
    this.repeatCooldownMs = 650,
  });

  final double motionOnsetThreshold;
  final int pauseBoundaryMs;
  final int maxUtteranceMs;
  final int minActiveFramesForAutoFinalize;
  final int repeatCooldownMs;

  ContinuousSigningPhase _phase = ContinuousSigningPhase.idle;
  final List<String> _tokens = <String>[];
  int _utteranceCounter = 0;
  int? _utteranceStartMs;
  int? _lastActiveMs;
  int? _lastTokenAtMs;
  int _activeFrameCount = 0;
  int _uncertainCount = 0;
  String? _lastCommittedToken;
  bool _sawBlankSinceLastToken = false;

  ContinuousSigningPhase get phase => _phase;
  List<String> get activeTokens => List<String>.unmodifiable(_tokens);
  int get utteranceId => _utteranceCounter;

  /// Observes one timestamped frame with [hasHands], [motionEnergy], an
  /// optional recognized [token] (pass `null` for blank / transition frames),
  /// and [sequenceMode] when an end-to-end neural translator handles decoding.
  ContinuousSegmentSnapshot observeFrame({
    required int timestampMs,
    required bool hasHands,
    required double motionEnergy,
    String? token,
    bool isUncertain = false,
    bool sequenceMode = false,
  }) {
    final normalizedToken = _normalizeToken(token);
    final isMoving = hasHands && motionEnergy >= motionOnsetThreshold;

    if (!hasHands && _tokens.isEmpty && _activeFrameCount == 0 && _utteranceStartMs == null) {
      _phase = ContinuousSigningPhase.idle;
      return ContinuousSegmentSnapshot(
        phase: _phase,
        activeTokens: const [],
        finalizedTokens: const [],
        utteranceId: _utteranceCounter,
        motionEnergy: motionEnergy,
        uncertainCount: _uncertainCount,
        startedAtMs: null,
        lastUpdatedAtMs: timestampMs,
      );
    }

    // Check pause or max-duration utterance boundary before processing new frame.
    if (_utteranceStartMs != null && _lastActiveMs != null) {
      final silenceDuration = timestampMs - _lastActiveMs!;
      final totalDuration = timestampMs - _utteranceStartMs!;
      final pauseReached =
          !hasHands && silenceDuration >= pauseBoundaryMs ||
          (!isMoving && normalizedToken == null && silenceDuration >= pauseBoundaryMs);
      final maxReached = totalDuration >= maxUtteranceMs;
      if ((pauseReached || maxReached) &&
          (_tokens.isNotEmpty || _activeFrameCount >= minActiveFramesForAutoFinalize)) {
        return _finalizeInternal(
          timestampMs,
          motionEnergy,
          requireTokens: !sequenceMode,
        );
      }
      if (!hasHands && silenceDuration >= pauseBoundaryMs && _tokens.isEmpty) {
        // Spurious short jitter without sustained signing resets cleanly to idle.
        reset();
        return ContinuousSegmentSnapshot(
          phase: _phase,
          activeTokens: const [],
          finalizedTokens: const [],
          utteranceId: _utteranceCounter,
          motionEnergy: motionEnergy,
          uncertainCount: 0,
          startedAtMs: null,
          lastUpdatedAtMs: timestampMs,
        );
      }
    }

    if (hasHands) {
      if (_utteranceStartMs == null) {
        _utteranceCounter++;
        _utteranceStartMs = timestampMs;
        _phase = ContinuousSigningPhase.signingStarted;
      } else if (_phase == ContinuousSigningPhase.idle ||
          _phase == ContinuousSigningPhase.finalizedUtterance) {
        _utteranceCounter++;
        _utteranceStartMs = timestampMs;
        _phase = ContinuousSigningPhase.signingStarted;
      }

      if (isMoving || normalizedToken != null || (sequenceMode && _activeFrameCount == 0)) {
        _lastActiveMs = timestampMs;
        _activeFrameCount++;
      } else {
        _lastActiveMs ??= timestampMs;
      }

      if (normalizedToken == null) {
        _sawBlankSinceLastToken = true;
        if (isUncertain) {
          _uncertainCount++;
          if (_tokens.isEmpty && _uncertainCount >= 4) {
            _phase = ContinuousSigningPhase.uncertain;
          }
        } else if (_tokens.isEmpty) {
          if (sequenceMode && _activeFrameCount >= minActiveFramesForAutoFinalize) {
            _phase = ContinuousSigningPhase.partialRecognition;
          } else {
            _phase = isMoving
                ? ContinuousSigningPhase.signingInProgress
                : ContinuousSigningPhase.signingStarted;
          }
        }
      } else {
        final canEmitRepeat = _lastCommittedToken == normalizedToken &&
            _sawBlankSinceLastToken &&
            _lastTokenAtMs != null &&
            (timestampMs - _lastTokenAtMs!) >= repeatCooldownMs;
        if (_lastCommittedToken != normalizedToken || canEmitRepeat) {
          _tokens.add(normalizedToken);
          _lastCommittedToken = normalizedToken;
          _lastTokenAtMs = timestampMs;
          _sawBlankSinceLastToken = false;
        }
        _uncertainCount = 0;
        _phase = ContinuousSigningPhase.partialRecognition;
      }
    } else if (_utteranceStartMs != null) {
      _sawBlankSinceLastToken = true;
      final silenceDuration = timestampMs - (_lastActiveMs ?? timestampMs);
      if ((_tokens.isNotEmpty ||
              (sequenceMode && _activeFrameCount >= minActiveFramesForAutoFinalize)) &&
          silenceDuration >= pauseBoundaryMs ~/ 2) {
        _phase = ContinuousSigningPhase.utteranceBoundary;
      }
    }

    return ContinuousSegmentSnapshot(
      phase: _phase,
      activeTokens: List<String>.unmodifiable(_tokens),
      finalizedTokens: const [],
      utteranceId: _utteranceCounter,
      motionEnergy: motionEnergy,
      uncertainCount: _uncertainCount,
      startedAtMs: _utteranceStartMs,
      lastUpdatedAtMs: timestampMs,
    );
  }

  /// Manually finalizes the active utterance (used by "Finish sentence" button).
  ContinuousSegmentSnapshot finishUtterance({
    int? timestampMs,
    double motionEnergy = 0.0,
    bool requireTokens = true,
  }) {
    final ts = timestampMs ?? _lastActiveMs ?? 0;
    if (_tokens.isEmpty && _activeFrameCount == 0) {
      _phase = ContinuousSigningPhase.idle;
      return ContinuousSegmentSnapshot(
        phase: _phase,
        activeTokens: const [],
        finalizedTokens: const [],
        utteranceId: _utteranceCounter,
        motionEnergy: motionEnergy,
        uncertainCount: _uncertainCount,
        startedAtMs: null,
        lastUpdatedAtMs: ts,
      );
    }
    return _finalizeInternal(
      ts,
      motionEnergy,
      requireTokens: requireTokens,
    );
  }

  ContinuousSegmentSnapshot _finalizeInternal(
    int timestampMs,
    double motionEnergy, {
    required bool requireTokens,
  }) {
    final finalized = List<String>.unmodifiable(_tokens);
    final hasSequence = !requireTokens && _activeFrameCount > 0;
    final didFinalize = finalized.isNotEmpty || hasSequence;
    final phase = didFinalize
        ? ContinuousSigningPhase.finalizedUtterance
        : ContinuousSigningPhase.uncertain;
    final currentId = _utteranceCounter;
    final started = _utteranceStartMs;

    _tokens.clear();
    _utteranceStartMs = null;
    _lastActiveMs = null;
    _lastTokenAtMs = null;
    _activeFrameCount = 0;
    _uncertainCount = 0;
    _lastCommittedToken = null;
    _sawBlankSinceLastToken = false;
    _phase = phase;

    return ContinuousSegmentSnapshot(
      phase: phase,
      activeTokens: const [],
      finalizedTokens: finalized,
      utteranceId: currentId,
      motionEnergy: motionEnergy,
      uncertainCount: 0,
      startedAtMs: started,
      lastUpdatedAtMs: timestampMs,
      didFinalize: didFinalize,
    );
  }

  String? _normalizeToken(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == 'unknown' ||
        trimmed == 'no_sign' ||
        trimmed == 'no_gesture' ||
        trimmed == '<blank>') {
      return null;
    }
    return trimmed;
  }

  void reset() {
    _phase = ContinuousSigningPhase.idle;
    _tokens.clear();
    _utteranceStartMs = null;
    _lastActiveMs = null;
    _lastTokenAtMs = null;
    _activeFrameCount = 0;
    _uncertainCount = 0;
    _lastCommittedToken = null;
    _sawBlankSinceLastToken = false;
  }
}
