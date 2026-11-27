import 'dart:math' as math;

import '../../gesturemind/presentation/preview_transform.dart';
import '../../mindpicture/data/object_detection.dart';
import 'biosense_entity.dart';

/// A validated living-being detection after class, score, bounds, screen, and NMS filtering.
class FilteredBioSenseDetection {
  const FilteredBioSenseDetection({
    required this.category,
    required this.modelClass,
    required this.confidence,
    required this.box,
    required this.horizontalPosition,
    required this.partialVisibility,
  });

  final BioSenseCategory category;
  final String modelClass;
  final double confidence;
  final BioSenseBox box;
  final String horizontalPosition;
  final bool partialVisibility;
}

/// Output of [BioSenseDetectionFilter.filter], including suppression diagnostics.
class DetectionFilterResult {
  const DetectionFilterResult({
    this.detections = const [],
    this.suppressedScreenDetections = 0,
    this.suppressedNmsDetections = 0,
    this.ignoredUnsupportedCount = 0,
  });

  final List<FilteredBioSenseDetection> detections;
  final int suppressedScreenDetections;
  final int suppressedNmsDetections;
  final int ignoredUnsupportedCount;
}

/// Rotates and optionally mirrors a pixel-space [BioSenseBox] from a raw camera
/// frame ([frameWidth] x [frameHeight]) into upright preview coordinates using
/// [rotateNormalizedPoint] from `preview_transform.dart`.
BioSenseBox uprightDetectionBox({
  required BioSenseBox box,
  required int frameWidth,
  required int frameHeight,
  required int rotationDegrees,
  bool mirror = false,
}) {
  if (frameWidth <= 0 || frameHeight <= 0) return box;

  final (x1, y1) = rotateNormalizedPoint(
    box.left / frameWidth,
    box.top / frameHeight,
    rotationDegrees,
    mirror: mirror,
  );
  final (x2, y2) = rotateNormalizedPoint(
    box.right / frameWidth,
    box.bottom / frameHeight,
    rotationDegrees,
    mirror: mirror,
  );

  final quarterTurns = ((rotationDegrees ~/ 90) % 4 + 4) % 4;
  final uprightW = quarterTurns.isOdd ? frameHeight.toDouble() : frameWidth.toDouble();
  final uprightH = quarterTurns.isOdd ? frameWidth.toDouble() : frameHeight.toDouble();

  return BioSenseBox(
    left: math.min(x1, x2) * uprightW,
    top: math.min(y1, y2) * uprightH,
    right: math.max(x1, x2) * uprightW,
    bottom: math.max(y1, y2) * uprightH,
  );
}

/// Filters raw [DetectedObject] outputs to verified COCO living classes with
/// threshold, geometry, screen-containment, edge-visibility, and NMS guards.
class BioSenseDetectionFilter {
  const BioSenseDetectionFilter({
    this.personMinScore = 0.45,
    this.animalMinScore = 0.40,
    this.screenMinScore = 0.40,
    this.minBoxDimension = 8.0,
    this.screenContainmentThreshold = 0.70,
    this.borderMarginRatio = 0.02,
    this.borderMarginPx = 4.0,
    this.iouThreshold = 0.45,
  });

  final double personMinScore;
  final double animalMinScore;
  final double screenMinScore;
  final double minBoxDimension;
  final double screenContainmentThreshold;
  final double borderMarginRatio;
  final double borderMarginPx;
  final double iouThreshold;

  /// Filters [objects] within an image of dimensions [imageWidth] x [imageHeight].
  DetectionFilterResult filter({
    required List<DetectedObject> objects,
    required int imageWidth,
    required int imageHeight,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0 || objects.isEmpty) {
      return const DetectionFilterResult();
    }

    final maxW = imageWidth.toDouble();
    final maxH = imageHeight.toDouble();

    final screenBoxes = <BioSenseBox>[];
    final livingCandidates = <_CandidateDetection>[];
    var ignoredUnsupported = 0;

    for (final obj in objects) {
      final normalized = BioSenseVisualCatalog.normalizeClass(obj.label);
      if (BioSenseVisualCatalog.screenContainerClasses.contains(normalized)) {
        if (obj.score >= screenMinScore) {
          final clamped = _clampBox(obj, maxW, maxH);
          if (clamped != null && clamped.area > 0.0) {
            screenBoxes.add(clamped);
          }
        }
        continue;
      }

      final category = BioSenseVisualCatalog.categoryForClass(normalized);
      if (category == null) {
        ignoredUnsupported++;
        continue;
      }

      final minScore =
          category == BioSenseCategory.person ? personMinScore : animalMinScore;
      if (!obj.score.isFinite || obj.score < minScore) {
        continue;
      }

      final clamped = _clampBox(obj, maxW, maxH);
      if (clamped == null ||
          clamped.width < minBoxDimension ||
          clamped.height < minBoxDimension) {
        continue;
      }

      livingCandidates.add(
        _CandidateDetection(
          category: category,
          modelClass: normalized,
          confidence: obj.score,
          box: clamped,
        ),
      );
    }

    var suppressedScreens = 0;
    final afterScreenGuard = <_CandidateDetection>[];
    for (final candidate in livingCandidates) {
      final insideScreen = screenBoxes.any(
        (screen) =>
            candidate.box.containmentRatioIn(screen) >= screenContainmentThreshold,
      );
      if (insideScreen) {
        suppressedScreens++;
      } else {
        afterScreenGuard.add(candidate);
      }
    }

    // Class-aware NMS ordered by confidence descending.
    afterScreenGuard.sort((a, b) => b.confidence.compareTo(a.confidence));

    var suppressedNms = 0;
    final kept = <FilteredBioSenseDetection>[];
    final marginX = math.max(borderMarginPx, maxW * borderMarginRatio);
    final marginY = math.max(borderMarginPx, maxH * borderMarginRatio);

    for (final candidate in afterScreenGuard) {
      final overlapsKeptSameClass = kept.any(
        (existing) =>
            existing.modelClass == candidate.modelClass &&
            existing.box.iouWith(candidate.box) >= iouThreshold,
      );
      if (overlapsKeptSameClass) {
        suppressedNms++;
        continue;
      }

      final b = candidate.box;
      final partialVisibility = b.left <= marginX ||
          (maxW - b.right) <= marginX ||
          b.top <= marginY ||
          (maxH - b.bottom) <= marginY;

      kept.add(
        FilteredBioSenseDetection(
          category: candidate.category,
          modelClass: candidate.modelClass,
          confidence: candidate.confidence,
          box: b,
          horizontalPosition: b.horizontalPosition(imageWidth),
          partialVisibility: partialVisibility,
        ),
      );
    }

    return DetectionFilterResult(
      detections: List.unmodifiable(kept),
      suppressedScreenDetections: suppressedScreens,
      suppressedNmsDetections: suppressedNms,
      ignoredUnsupportedCount: ignoredUnsupported,
    );
  }

  BioSenseBox? _clampBox(DetectedObject obj, double maxW, double maxH) {
    final left = obj.left.toDouble().clamp(0.0, maxW);
    final top = obj.top.toDouble().clamp(0.0, maxH);
    final right = obj.right.toDouble().clamp(0.0, maxW);
    final bottom = obj.bottom.toDouble().clamp(0.0, maxH);
    if (right <= left || bottom <= top) return null;
    return BioSenseBox(left: left, top: top, right: right, bottom: bottom);
  }
}

class _CandidateDetection {
  const _CandidateDetection({
    required this.category,
    required this.modelClass,
    required this.confidence,
    required this.box,
  });

  final BioSenseCategory category;
  final String modelClass;
  final double confidence;
  final BioSenseBox box;
}
