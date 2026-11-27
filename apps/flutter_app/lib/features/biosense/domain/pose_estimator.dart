import 'dart:math' as math;

import 'biosense_entity.dart';

/// Single pose landmark in normalized `[0..1]` image coordinates.
class PoseLandmarkPoint {
  const PoseLandmarkPoint({
    required this.x,
    required this.y,
    this.visibility = 1.0,
    this.presence = 1.0,
  });

  final double x;
  final double y;
  final double visibility;
  final double presence;
}

/// Output pose skeleton from a pose estimator, with landmarks in `[0..1]` image coords.
class DetectedPose {
  const DetectedPose({
    required this.landmarks,
    this.boundingBox,
  });

  final List<PoseLandmarkPoint> landmarks;

  /// Optional normalized `[0..1]` bounding box when supplied by a pose backend.
  final BioSenseBox? boundingBox;
}

/// Optional pose estimation seam; never fabricates posture when unbundled.
abstract class PoseEstimator {
  bool get isModelAvailable;
  String? get modelVersion;
  Future<void> initialize();
  Future<List<DetectedPose>> estimatePoses(String imagePath);
  Future<void> dispose();
}

/// Safe default when no pose model asset is bundled with the app.
class DefaultUnbundledPoseEstimator implements PoseEstimator {
  const DefaultUnbundledPoseEstimator();

  @override
  bool get isModelAvailable => false;

  @override
  String? get modelVersion => null;

  @override
  Future<void> initialize() async {}

  @override
  Future<List<DetectedPose>> estimatePoses(String imagePath) async => const [];

  @override
  Future<void> dispose() async {}
}

/// Geometric coarse posture classifier using MediaPipe 33-landmark indices.
///
/// Only emits [BioSensePosture.standing], [BioSensePosture.sitting], or
/// [BioSensePosture.other] when landmark visibility and leg/torso alignment
/// are unambiguous; returns [BioSensePosture.unknown] otherwise. Never claims
/// medical or injury status.
class CoarsePostureClassifier {
  const CoarsePostureClassifier({
    this.minVisibility = 0.5,
  });

  static const int leftShoulderIndex = 11;
  static const int rightShoulderIndex = 12;
  static const int leftHipIndex = 23;
  static const int rightHipIndex = 24;
  static const int leftKneeIndex = 25;
  static const int rightKneeIndex = 26;
  static const int leftAnkleIndex = 27;
  static const int rightAnkleIndex = 28;
  static const int requiredMinLandmarks = 29;

  final double minVisibility;

  /// Classifies a single [DetectedPose] into a coarse [BioSensePosture].
  BioSensePosture classify(DetectedPose pose) {
    final landmarks = pose.landmarks;
    if (landmarks.length < requiredMinLandmarks) {
      return BioSensePosture.unknown;
    }

    final shoulder = _midpoint(
      landmarks[leftShoulderIndex],
      landmarks[rightShoulderIndex],
    );
    final hip = _midpoint(
      landmarks[leftHipIndex],
      landmarks[rightHipIndex],
    );
    final knee = _midpoint(
      landmarks[leftKneeIndex],
      landmarks[rightKneeIndex],
    );
    if (shoulder == null || hip == null || knee == null) {
      return BioSensePosture.unknown;
    }

    final torsoDx = (hip.$1 - shoulder.$1).abs();
    final torsoDy = hip.$2 - shoulder.$2;
    final torsoLen = math.sqrt(torsoDx * torsoDx + torsoDy * torsoDy);
    if (!torsoLen.isFinite || torsoLen < 0.03) {
      return BioSensePosture.unknown;
    }

    // Non-upright torso (e.g. horizontal or deeply bent) is classified as other
    // when clearly non-vertical, or unknown if upside-down/degenerate.
    if (torsoDy < torsoLen * 0.55) {
      if (torsoDx >= torsoLen * 0.70) {
        return BioSensePosture.other;
      }
      return BioSensePosture.unknown;
    }

    final ankle = _midpoint(
      landmarks[leftAnkleIndex],
      landmarks[rightAnkleIndex],
    );

    final hipToKneeDy = knee.$2 - hip.$2;
    final hipKneeRatio = hipToKneeDy / torsoDy;
    final thighDx = (knee.$1 - hip.$1).abs();
    final thighLen = math.sqrt(thighDx * thighDx + hipToKneeDy * hipToKneeDy);

    if (hipKneeRatio < -0.25) {
      return BioSensePosture.other;
    }

    if (ankle != null) {
      final kneeToAnkleDy = ankle.$2 - knee.$2;
      final hipToAnkleDy = ankle.$2 - hip.$2;
      final legVerticalRatio = hipToAnkleDy / torsoDy;

      if (hipKneeRatio >= 0.55 &&
          (kneeToAnkleDy / torsoDy) >= 0.45 &&
          legVerticalRatio >= 1.15 &&
          thighDx <= torsoLen * 0.65) {
        return BioSensePosture.standing;
      }

      if (hipKneeRatio >= -0.25 &&
          hipKneeRatio < 0.42 &&
          torsoDy >= torsoLen * 0.65 &&
          (thighDx >= 0.03 || kneeToAnkleDy >= 0.25 * torsoDy)) {
        return BioSensePosture.sitting;
      }

      return BioSensePosture.unknown;
    }

    // Without visible ankles, only clear horizontal-thigh sitting is safe to emit.
    if (hipKneeRatio >= -0.20 &&
        hipKneeRatio < 0.35 &&
        torsoDy >= torsoLen * 0.65 &&
        thighLen >= torsoLen * 0.30) {
      return BioSensePosture.sitting;
    }

    return BioSensePosture.unknown;
  }

  /// Computes the normalized `(x, y)` torso/hip midpoint for spatial matching.
  (double, double)? torsoMidpoint(DetectedPose pose) {
    final landmarks = pose.landmarks;
    if (landmarks.length <= rightHipIndex) return null;

    final shoulder = _midpoint(
      landmarks[leftShoulderIndex],
      landmarks[rightShoulderIndex],
    );
    final hip = _midpoint(
      landmarks[leftHipIndex],
      landmarks[rightHipIndex],
    );

    if (shoulder != null && hip != null) {
      return ((shoulder.$1 + hip.$1) / 2.0, (shoulder.$2 + hip.$2) / 2.0);
    }
    return hip ?? shoulder;
  }

  (double, double)? _midpoint(PoseLandmarkPoint a, PoseLandmarkPoint b) {
    final aValid = _isVisible(a);
    final bValid = _isVisible(b);
    if (aValid && bValid) {
      return ((a.x + b.x) / 2.0, (a.y + b.y) / 2.0);
    }
    if (aValid) return (a.x, a.y);
    if (bValid) return (b.x, b.y);
    return null;
  }

  bool _isVisible(PoseLandmarkPoint point) =>
      point.x.isFinite &&
      point.y.isFinite &&
      point.visibility >= minVisibility &&
      point.presence >= minVisibility;
}

/// Matches [poses] to tracked [people] (`category == BioSenseCategory.person`)
/// only when a pose's torso/hip midpoint falls strictly inside a single
/// unambiguous person bounding box. Ambiguous or overlapping matches yield
/// [BioSensePosture.unknown].
Map<String, BioSensePosture> matchPosesToPeople({
  required List<DetectedPose> poses,
  required List<BioSenseEntity> people,
  required int imageWidth,
  required int imageHeight,
  CoarsePostureClassifier classifier = const CoarsePostureClassifier(),
}) {
  final personEntities =
      people.where((e) => e.category == BioSenseCategory.person).toList();
  final assignments = <String, BioSensePosture>{
    for (final person in personEntities) person.trackId: BioSensePosture.unknown,
  };

  if (imageWidth <= 0 || imageHeight <= 0 || poses.isEmpty || personEntities.isEmpty) {
    return assignments;
  }

  final matchedIds = <String>{};
  final ambiguousIds = <String>{};

  for (final pose in poses) {
    final midpoint = classifier.torsoMidpoint(pose);
    if (midpoint == null) continue;

    final px = midpoint.$1 * imageWidth;
    final py = midpoint.$2 * imageHeight;

    final containing = <BioSenseEntity>[];
    for (final person in personEntities) {
      final b = person.boundingBox;
      if (px > b.left && px < b.right && py > b.top && py < b.bottom) {
        containing.add(person);
      }
    }

    if (containing.length != 1) {
      // Refuse to guess when 0 or multiple overlapping boxes contain the pose.
      continue;
    }

    final targetId = containing.single.trackId;
    if (!matchedIds.add(targetId)) {
      ambiguousIds.add(targetId);
      assignments[targetId] = BioSensePosture.unknown;
      continue;
    }

    if (!ambiguousIds.contains(targetId)) {
      assignments[targetId] = classifier.classify(pose);
    }
  }

  return assignments;
}
