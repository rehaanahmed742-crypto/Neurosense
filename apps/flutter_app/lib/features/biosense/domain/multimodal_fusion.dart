import 'dart:math' as math;

import 'audio_events.dart';
import 'biosense_entity.dart';
import 'environment_summary.dart';
import 'voice_activity_detector.dart';

/// Fused multimodal state keeping visual and audio evidence strictly separate.
class FusedBioSenseState {
  const FusedBioSenseState({
    required this.mode,
    required this.timestamp,
    required this.counts,
    required this.entities,
    required this.audioResult,
    required this.voiceActivity,
    required this.audioExpired,
    required this.visualConfidenceNote,
    required this.audioConfidenceNote,
    required this.uncertaintyIndicators,
    required this.summaryText,
  });

  final BioSenseOperatingMode mode;
  final DateTime timestamp;
  final BioSenseCounts counts;
  final List<BioSenseEntity> entities;
  final AudioClassificationResult? audioResult;
  final VoiceActivityResult? voiceActivity;
  final bool audioExpired;

  /// Visual confidence description (never merged with audio scores).
  final String visualConfidenceNote;

  /// Audio confidence description (never merged with visual scores).
  final String audioConfidenceNote;

  final List<String> uncertaintyIndicators;
  final String summaryText;
}

/// Fuses visual tracking, audio event classification, and VAD with strict
/// provenance separation and timestamp expiration.
class MultimodalFusionEngine {
  const MultimodalFusionEngine({
    this.audioEvidenceTtl = const Duration(seconds: 8),
    this.summaryEngine = const EnvironmentSummaryEngine(),
  });

  final Duration audioEvidenceTtl;
  final EnvironmentSummaryEngine summaryEngine;

  FusedBioSenseState fuse({
    required BioSenseOperatingMode mode,
    required DateTime now,
    BioSenseCounts? counts,
    List<BioSenseEntity> entities = const [],
    AudioClassificationResult? audioResult,
    VoiceActivityResult? voiceActivity,
    DateTime? voiceActivityTimestamp,
  }) {
    final isAudioOnly = mode == BioSenseOperatingMode.audioScan;
    final effectiveCounts =
        isAudioOnly ? const BioSenseCounts() : (counts ?? const BioSenseCounts());
    final effectiveEntities = isAudioOnly
        ? const <BioSenseEntity>[]
        : List<BioSenseEntity>.unmodifiable(entities);

    var audioClassificationExpired = false;
    AudioClassificationResult? activeAudioResult = audioResult;
    if (audioResult != null && now.difference(audioResult.timestamp) > audioEvidenceTtl) {
      audioClassificationExpired = true;
      activeAudioResult = null;
    }

    var vadExpired = false;
    VoiceActivityResult? activeVoiceActivity = voiceActivity;
    if (voiceActivity != null) {
      final vaTs = voiceActivityTimestamp ?? voiceActivity.timestamp;
      if (vaTs != null) {
        if (now.difference(vaTs) > audioEvidenceTtl) {
          vadExpired = true;
          activeVoiceActivity = null;
        }
      } else if (audioClassificationExpired) {
        // Without a separate timestamp, VAD from the expired scan expires too.
        vadExpired = true;
        activeVoiceActivity = null;
      }
    }

    final audioExpired = audioClassificationExpired || vadExpired;

    final visualConfidenceNote = _buildVisualConfidenceNote(
      mode: mode,
      counts: effectiveCounts,
      entities: effectiveEntities,
    );
    final audioConfidenceNote = _buildAudioConfidenceNote(
      mode: mode,
      audioExpired: audioExpired,
      audioResult: activeAudioResult,
      voiceActivity: activeVoiceActivity,
    );
    final uncertaintyIndicators = _buildUncertaintyIndicators(
      mode: mode,
      counts: effectiveCounts,
      entities: effectiveEntities,
      audioExpired: audioExpired,
      audioResult: activeAudioResult,
      voiceActivity: activeVoiceActivity,
    );

    final preliminary = FusedBioSenseState(
      mode: mode,
      timestamp: now,
      counts: effectiveCounts,
      entities: effectiveEntities,
      audioResult: activeAudioResult,
      voiceActivity: activeVoiceActivity,
      audioExpired: audioExpired,
      visualConfidenceNote: visualConfidenceNote,
      audioConfidenceNote: audioConfidenceNote,
      uncertaintyIndicators: List.unmodifiable(uncertaintyIndicators),
      summaryText: '',
    );

    return FusedBioSenseState(
      mode: preliminary.mode,
      timestamp: preliminary.timestamp,
      counts: preliminary.counts,
      entities: preliminary.entities,
      audioResult: preliminary.audioResult,
      voiceActivity: preliminary.voiceActivity,
      audioExpired: preliminary.audioExpired,
      visualConfidenceNote: preliminary.visualConfidenceNote,
      audioConfidenceNote: preliminary.audioConfidenceNote,
      uncertaintyIndicators: preliminary.uncertaintyIndicators,
      summaryText: summaryEngine.summarize(preliminary),
    );
  }

  String _buildVisualConfidenceNote({
    required BioSenseOperatingMode mode,
    required BioSenseCounts counts,
    required List<BioSenseEntity> entities,
  }) {
    if (mode == BioSenseOperatingMode.audioScan) {
      return 'Visual detection inactive in Audio Scan mode.';
    }
    final visible = entities
        .where((e) => e.visibilityStatus == BioSenseVisibilityStatus.visible)
        .toList();
    if (visible.isEmpty && counts.totalVisibleEntities == 0) {
      return 'Visual (${BioSenseVisualCatalog.detectorModelVersion}): no supported people or animals above detection threshold.';
    }
    if (visible.isEmpty) {
      return 'Visual (${BioSenseVisualCatalog.detectorModelVersion}): ${counts.totalVisibleEntities} visible entity/entities (independent of audio confidence).';
    }

    var minConf = visible.first.confidence;
    var maxConf = visible.first.confidence;
    for (final entity in visible) {
      minConf = math.min(minConf, entity.confidence);
      maxConf = math.max(maxConf, entity.confidence);
    }
    final scope = mode == BioSenseOperatingMode.snapshot
        ? 'single-frame snapshot'
        : 'active frame tracking';
    return 'Visual (${BioSenseVisualCatalog.detectorModelVersion}, $scope): '
        '${visible.length} visible entity/entities, '
        'confidence ${(minConf * 100).round()}%–${(maxConf * 100).round()}% '
        '(kept separate from audio confidence).';
  }

  String _buildAudioConfidenceNote({
    required BioSenseOperatingMode mode,
    required bool audioExpired,
    required AudioClassificationResult? audioResult,
    required VoiceActivityResult? voiceActivity,
  }) {
    if (audioExpired) {
      return 'Previous audio evidence expired (> ${audioEvidenceTtl.inSeconds}s old) and is excluded.';
    }
    if (audioResult != null) {
      final baselinePct = (audioResult.reportedModelAccuracy * 100).toStringAsFixed(2);
      if (audioResult.isUncertain || audioResult.topPrediction == null) {
        final reason = audioResult.uncertainReason ?? 'low confidence';
        return 'Audio (${audioResult.modelVersion}, $baselinePct% ESC-50 baseline): '
            'uncertain ($reason).';
      }
      final top = audioResult.topPrediction!;
      return 'Audio (${audioResult.modelVersion}, $baselinePct% ESC-50 baseline): '
          'possible "${top.label}" at ${(top.confidence * 100).toStringAsFixed(0)}% '
          '(kept separate from visual confidence).';
    }
    if (voiceActivity != null) {
      return 'Audio VAD only: ${voiceActivity.status.name} (no speaker ID or count).';
    }
    if (mode == BioSenseOperatingMode.liveVision) {
      return 'Audio scan inactive in Live Vision mode.';
    }
    if (mode == BioSenseOperatingMode.snapshot) {
      return 'Audio scan not included in Snapshot mode.';
    }
    return 'No recent audio scan available.';
  }

  List<String> _buildUncertaintyIndicators({
    required BioSenseOperatingMode mode,
    required BioSenseCounts counts,
    required List<BioSenseEntity> entities,
    required bool audioExpired,
    required AudioClassificationResult? audioResult,
    required VoiceActivityResult? voiceActivity,
  }) {
    final indicators = <String>[];

    if (mode != BioSenseOperatingMode.audioScan && entities.isNotEmpty) {
      if (entities.any((e) => e.partialVisibility)) {
        indicators.add(
          'One or more visual detections are partially visible or near frame edges.',
        );
      }
      if (entities.any((e) => e.motionStatus != BioSenseMotionStatus.unknown)) {
        indicators.add(
          'Apparent motion is measured in image coordinates only; camera motion is not separated.',
        );
      }
      if (entities.any((e) => e.posture == BioSensePosture.unknown)) {
        indicators.add(
          'Body posture is unavailable (no validated pose estimation model bundled).',
        );
      }
      if (counts.suppressedScreenDetections > 0) {
        indicators.add(
          '${counts.suppressedScreenDetections} detection(s) inside screen or device boxes were suppressed.',
        );
      }
    }

    if (audioExpired) {
      indicators.add(
        'Audio evidence expired after ${audioEvidenceTtl.inSeconds}s and was cleared.',
      );
    }

    if (audioResult != null) {
      final baselinePct = (audioResult.reportedModelAccuracy * 100).toStringAsFixed(2);
      indicators.add(
        'Audio classifier (${audioResult.modelVersion}) reports $baselinePct% baseline ESC-50 accuracy; predictions are possible classes only.',
      );
      final diag = audioResult.diagnostics;
      if (diag != null && diag.isNearSilence) {
        indicators.add('Audio input was near silence (< -55 dBFS).');
      }
      if (diag != null && diag.isClipped) {
        indicators.add('Audio input had clipping (> 1% full-scale samples).');
      }
      if (audioResult.isUncertain && audioResult.uncertainReason != null) {
        indicators.add(audioResult.uncertainReason!);
      }
    }

    if (voiceActivity != null) {
      if (voiceActivity.status == VoiceActivityStatus.uncertain) {
        indicators.add(
          'Voice activity detection was uncertain (borderline, noisy, or short clip).',
        );
      }
      indicators.add(
        'Voice activity detection does not identify speakers or count speakers.',
      );
    }

    if (mode == BioSenseOperatingMode.multimodal &&
        audioResult != null &&
        !audioResult.isUncertain &&
        counts.visibleAnimals > 0) {
      indicators.add(
        'Visual and audio evidence are independent; detected sounds are not attributed to a specific visible animal.',
      );
    }

    return indicators;
  }
}
