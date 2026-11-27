import 'dart:math' as math;

import 'biosense_entity.dart';
import 'detection_filter.dart';

/// Snapshot emitted by [MultiObjectTracker.update] for a single processed frame.
class BioSenseTrackingSnapshot {
  const BioSenseTrackingSnapshot({
    required this.entities,
    required this.counts,
    this.suppressedDuplicateDetections = 0,
  });

  /// Confirmed non-expired entities (`visible` and short-term `occluded`).
  final List<BioSenseEntity> entities;
  final BioSenseCounts counts;
  final int suppressedDuplicateDetections;
}

class _CenterSample {
  const _CenterSample({
    required this.cx,
    required this.cy,
    required this.boxWidth,
  });

  final double cx;
  final double cy;
  final double boxWidth;
}

class _TrackState {
  _TrackState({
    required this.category,
    required this.modelClass,
    required this.confidence,
    required this.box,
    required this.horizontalPosition,
    required this.firstDetectedAt,
    required this.lastDetectedAt,
    required this.partialVisibility,
    required this.posture,
    required this.isConfirmed,
    this.trackId,
  }) : history = [
          _CenterSample(
            cx: box.centerX,
            cy: box.centerY,
            boxWidth: box.width,
          ),
        ];

  String? trackId;
  final BioSenseCategory category;
  final String modelClass;
  double confidence;
  BioSenseBox box;
  String horizontalPosition;
  final DateTime firstDetectedAt;
  DateTime lastDetectedAt;
  BioSenseVisibilityStatus visibilityStatus = BioSenseVisibilityStatus.visible;
  BioSenseMotionStatus motionStatus = BioSenseMotionStatus.unknown;
  BioSenseMotionDirection motionDirection = BioSenseMotionDirection.unknown;
  BioSensePosture posture;
  bool partialVisibility;
  bool isConfirmed;
  int hitCount = 1;
  int missedFrames = 0;
  final List<_CenterSample> history;

  BioSenseBox predictedBox(double maxW, double maxH) {
    if (history.length < 2) return box;
    final prev = history[history.length - 2];
    final curr = history.last;
    final vx = curr.cx - prev.cx;
    final vy = curr.cy - prev.cy;
    return BioSenseBox(
      left: (box.left + vx).clamp(0.0, maxW),
      top: (box.top + vy).clamp(0.0, maxH),
      right: (box.right + vx).clamp(0.0, maxW),
      bottom: (box.bottom + vy).clamp(0.0, maxH),
    );
  }
}

/// Session-local anonymous multi-object tracker with short-term occlusion
/// tolerance, duplicate suppression, and image-coordinate movement analysis.
class MultiObjectTracker {
  MultiObjectTracker({
    this.minHitsToConfirm = 2,
    this.maxMissedFrames = 3,
    this.maxOcclusionAge = const Duration(milliseconds: 1800),
    this.iouMatchThreshold = 0.25,
    this.maxNormalizedCentroidDistance = 0.22,
    this.duplicateIouThreshold = 0.55,
    this.centerHistoryLimit = 6,
    this.evidenceSource = 'camera_object_detector',
    this.modelVersion = BioSenseVisualCatalog.detectorModelVersion,
  });

  final int minHitsToConfirm;
  final int maxMissedFrames;
  final Duration maxOcclusionAge;
  final double iouMatchThreshold;
  final double maxNormalizedCentroidDistance;
  final double duplicateIouThreshold;
  final int centerHistoryLimit;
  final String evidenceSource;
  final String modelVersion;

  final List<_TrackState> _tracks = [];
  final Map<String, int> _classCounters = {};
  int _sessionTracksCreated = 0;

  /// Clears all active tracks and resets session-local anonymous ID counters.
  void reset() {
    _tracks.clear();
    _classCounters.clear();
    _sessionTracksCreated = 0;
  }

  /// Updates tracks with [filtered] detections for a frame of [imageWidth] x
  /// [imageHeight] at [timestamp].
  BioSenseTrackingSnapshot update({
    required DetectionFilterResult filtered,
    required int imageWidth,
    required int imageHeight,
    required DateTime timestamp,
    Map<int, BioSensePosture> poseByDetectionIndex = const {},
    bool poseModelAvailable = false,
  }) {
    final detections = filtered.detections;
    final safeW = imageWidth > 0 ? imageWidth.toDouble() : 1.0;
    final safeH = imageHeight > 0 ? imageHeight.toDouble() : 1.0;

    // Build all class-consistent association candidates and assign greedily.
    final candidates = <_MatchCandidate>[];
    for (var ti = 0; ti < _tracks.length; ti++) {
      final track = _tracks[ti];
      final predBox = track.predictedBox(safeW, safeH);
      for (var di = 0; di < detections.length; di++) {
        final det = detections[di];
        if (track.modelClass != det.modelClass) continue;

        final iou = track.box.iouWith(det.box);
        final predIou = predBox.iouWith(det.box);
        final lastDist = _normalizedDistance(
          track.box.centerX,
          track.box.centerY,
          det.box.centerX,
          det.box.centerY,
          safeW,
          safeH,
        );
        final predDist = _normalizedDistance(
          predBox.centerX,
          predBox.centerY,
          det.box.centerX,
          det.box.centerY,
          safeW,
          safeH,
        );
        final bestIou = math.max(iou, predIou);
        final bestDist = math.min(lastDist, predDist);

        if (bestIou >= iouMatchThreshold || bestDist <= maxNormalizedCentroidDistance) {
          final cost = predDist - predIou;
          candidates.add(_MatchCandidate(ti, di, cost));
        }
      }
    }

    candidates.sort((a, b) => a.cost.compareTo(b.cost));

    final matchedTracks = <int>{};
    final matchedDetections = <int>{};
    final matchedTrackDetections = <int, int>{};

    for (final candidate in candidates) {
      if (matchedTracks.contains(candidate.trackIndex) ||
          matchedDetections.contains(candidate.detectionIndex)) {
        continue;
      }
      matchedTracks.add(candidate.trackIndex);
      matchedDetections.add(candidate.detectionIndex);
      matchedTrackDetections[candidate.trackIndex] = candidate.detectionIndex;
    }

    // Update matched tracks.
    for (final entry in matchedTrackDetections.entries) {
      final track = _tracks[entry.key];
      final det = detections[entry.value];
      final posture =
          det.category == BioSenseCategory.person && poseModelAvailable
              ? (poseByDetectionIndex[entry.value] ?? BioSensePosture.unknown)
              : BioSensePosture.unknown;

      track
        ..confidence = det.confidence
        ..box = det.box
        ..horizontalPosition = det.horizontalPosition
        ..lastDetectedAt = timestamp
        ..visibilityStatus = BioSenseVisibilityStatus.visible
        ..partialVisibility = det.partialVisibility
        ..posture = posture
        ..missedFrames = 0
        ..hitCount += 1;

      track.history.add(
        _CenterSample(
          cx: det.box.centerX,
          cy: det.box.centerY,
          boxWidth: det.box.width,
        ),
      );
      if (track.history.length > centerHistoryLimit) {
        track.history.removeAt(0);
      }

      if (!track.isConfirmed && track.hitCount >= minHitsToConfirm) {
        track.isConfirmed = true;
        track.trackId ??= _allocateTrackId(track.modelClass);
        _sessionTracksCreated++;
      }

      _updateMotion(track, imageWidth: imageWidth, imageHeight: imageHeight);
    }

    // Handle unmatched tracks: unconfirmed noise drops immediately; confirmed
    // tracks enter short-term occlusion until frame/age limits expire.
    final survivingTracks = <_TrackState>[];
    for (var ti = 0; ti < _tracks.length; ti++) {
      final track = _tracks[ti];
      if (matchedTracks.contains(ti)) {
        survivingTracks.add(track);
        continue;
      }
      if (!track.isConfirmed) {
        continue;
      }
      track.missedFrames += 1;
      final ageSinceSeen = timestamp.difference(track.lastDetectedAt);
      if (track.missedFrames > maxMissedFrames || ageSinceSeen > maxOcclusionAge) {
        continue;
      }
      track
        ..visibilityStatus = BioSenseVisibilityStatus.occluded
        ..motionStatus = BioSenseMotionStatus.unknown
        ..motionDirection = BioSenseMotionDirection.unknown;
      survivingTracks.add(track);
    }
    _tracks
      ..clear()
      ..addAll(survivingTracks);

    // Suppress duplicate unmatched detections overlapping already-matched tracks,
    // and create new tracks for genuinely new detections.
    var suppressedDuplicates = 0;
    for (var di = 0; di < detections.length; di++) {
      if (matchedDetections.contains(di)) continue;
      final det = detections[di];

      final overlapsMatched = matchedTracks.any((origTi) {
        final detIdx = matchedTrackDetections[origTi]!;
        final matchedDet = detections[detIdx];
        return matchedDet.modelClass == det.modelClass &&
            matchedDet.box.iouWith(det.box) >= duplicateIouThreshold;
      });
      if (overlapsMatched) {
        suppressedDuplicates++;
        continue;
      }

      final confirmed = minHitsToConfirm <= 1;
      final posture =
          det.category == BioSenseCategory.person && poseModelAvailable
              ? (poseByDetectionIndex[di] ?? BioSensePosture.unknown)
              : BioSensePosture.unknown;

      String? assignedId;
      if (confirmed) {
        assignedId = _allocateTrackId(det.modelClass);
        _sessionTracksCreated++;
      }

      _tracks.add(
        _TrackState(
          category: det.category,
          modelClass: det.modelClass,
          confidence: det.confidence,
          box: det.box,
          horizontalPosition: det.horizontalPosition,
          firstDetectedAt: timestamp,
          lastDetectedAt: timestamp,
          partialVisibility: det.partialVisibility,
          posture: posture,
          isConfirmed: confirmed,
          trackId: assignedId,
        ),
      );
    }

    // Build output entities & counts from confirmed active tracks.
    final entities = <BioSenseEntity>[];
    var visiblePeople = 0;
    var visibleAnimals = 0;
    final animalCategoryCounts = <String, int>{};

    for (final track in _tracks) {
      if (!track.isConfirmed || track.trackId == null) continue;

      if (track.visibilityStatus == BioSenseVisibilityStatus.visible) {
        if (track.category == BioSenseCategory.person) {
          visiblePeople++;
        } else {
          visibleAnimals++;
          animalCategoryCounts[track.modelClass] =
              (animalCategoryCounts[track.modelClass] ?? 0) + 1;
        }
      }

      entities.add(
        BioSenseEntity(
          trackId: track.trackId!,
          category: track.category,
          modelClass: track.modelClass,
          confidence: track.confidence,
          boundingBox: track.box,
          horizontalPosition: track.horizontalPosition,
          firstDetectedAt: track.firstDetectedAt,
          lastDetectedAt: track.lastDetectedAt,
          visibilityStatus: track.visibilityStatus,
          motionStatus: track.motionStatus,
          motionDirection: track.motionDirection,
          posture: track.posture,
          evidenceSource: evidenceSource,
          modelVersion: modelVersion,
          uncertaintyMetadata: {
            'camera_motion_unseparated': true,
            'pose_model_available': poseModelAvailable,
            'partial_visibility': track.partialVisibility,
          },
          hitCount: track.hitCount,
          missedFrames: track.missedFrames,
          partialVisibility: track.partialVisibility,
          isConfirmed: track.isConfirmed,
        ),
      );
    }

    return BioSenseTrackingSnapshot(
      entities: List.unmodifiable(entities),
      counts: BioSenseCounts(
        visiblePeople: visiblePeople,
        visibleAnimals: visibleAnimals,
        animalCategoryCounts: Map.unmodifiable(animalCategoryCounts),
        activeTrackCount: entities.length,
        sessionTracksCreated: _sessionTracksCreated,
        suppressedScreenDetections: filtered.suppressedScreenDetections,
      ),
      suppressedDuplicateDetections: suppressedDuplicates,
    );
  }

  String _allocateTrackId(String modelClass) {
    final next = (_classCounters[modelClass] ?? 0) + 1;
    _classCounters[modelClass] = next;
    final display = modelClass.isEmpty
        ? 'Entity'
        : '${modelClass[0].toUpperCase()}${modelClass.substring(1)}';
    return '$display #$next';
  }

  double _normalizedDistance(
    double x1,
    double y1,
    double x2,
    double y2,
    double width,
    double height,
  ) {
    final dx = (x1 - x2) / width;
    final dy = (y1 - y2) / height;
    return math.sqrt(dx * dx + dy * dy);
  }

  void _updateMotion(
    _TrackState track, {
    required int imageWidth,
    required int imageHeight,
  }) {
    final history = track.history;
    if (history.length < 2 || imageWidth <= 0 || imageHeight <= 0) {
      track
        ..motionStatus = BioSenseMotionStatus.unknown
        ..motionDirection = BioSenseMotionDirection.unknown;
      return;
    }

    // Smooth jitter by comparing the older half of the bounded history to the
    // newer half.
    final split = history.length ~/ 2;
    final oldSlice = history.sublist(0, split);
    final newSlice = history.sublist(split);

    final oldCx = _mean(oldSlice.map((s) => s.cx));
    final oldCy = _mean(oldSlice.map((s) => s.cy));
    final newCx = _mean(newSlice.map((s) => s.cx));
    final newCy = _mean(newSlice.map((s) => s.cy));
    final avgBoxW = math.max(1.0, _mean(history.map((s) => s.boxWidth)));

    final dxPx = newCx - oldCx;
    final dyPx = newCy - oldCy;
    final normDx = dxPx / imageWidth;
    final normDy = dyPx / imageHeight;
    final boxNormDx = dxPx / avgBoxW;
    final totalDisp = math.sqrt(normDx * normDx + normDy * normDy);

    if (totalDisp < 0.015 && boxNormDx.abs() < 0.08) {
      track
        ..motionStatus = BioSenseMotionStatus.stationary
        ..motionDirection = BioSenseMotionDirection.stationary;
      return;
    }

    track.motionStatus = BioSenseMotionStatus.moving;
    if (normDx <= -0.012 || boxNormDx <= -0.06) {
      track.motionDirection = BioSenseMotionDirection.left;
    } else if (normDx >= 0.012 || boxNormDx >= 0.06) {
      track.motionDirection = BioSenseMotionDirection.right;
    } else {
      track.motionDirection = BioSenseMotionDirection.unknown;
    }
  }

  double _mean(Iterable<double> values) {
    var sum = 0.0;
    var count = 0;
    for (final v in values) {
      sum += v;
      count++;
    }
    return count == 0 ? 0.0 : sum / count;
  }
}

class _MatchCandidate {
  const _MatchCandidate(this.trackIndex, this.detectionIndex, this.cost);

  final int trackIndex;
  final int detectionIndex;
  final double cost;
}
