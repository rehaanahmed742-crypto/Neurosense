import 'dart:math' as math;
import 'dart:ui';

import '../presentation/preview_transform.dart';
import 'multi_hand_landmarks.dart';

/// Canonical upper-body pose landmarks (MediaPipe Pose 33-point indices):
/// nose (0), left/right shoulder (11, 12), left/right elbow (13, 14),
/// left/right wrist (15, 16), left/right hip (23, 24).
class UpperBodyPoseObservation {
  const UpperBodyPoseObservation({
    required this.points,
    this.visibility,
  });

  static const List<int> canonicalPoseIndices = [
    0,
    11,
    12,
    13,
    14,
    15,
    16,
    23,
    24,
  ];

  /// Slices the 9 canonical upper-body landmarks from a 33-point MediaPipe pose.
  static UpperBodyPoseObservation? fromMediaPipe33(
    List<Offset> landmarks, {
    List<double>? visibility,
  }) {
    if (landmarks.length < 25) return null;
    final pts = <Offset>[
      for (final idx in canonicalPoseIndices) landmarks[idx],
    ];
    final vis = visibility != null && visibility.length >= 25
        ? <double>[for (final idx in canonicalPoseIndices) visibility[idx]]
        : null;
    return UpperBodyPoseObservation(points: pts, visibility: vis);
  }

  final List<Offset> points;
  final List<double>? visibility;
}

/// Extracted `isl-multimodal-holistic-v1` (115-float) frame vector.
class MultimodalFrameResult {
  MultimodalFrameResult({
    required List<double> features,
    required this.leftPresent,
    required this.rightPresent,
    required this.poseValid,
    required this.motionEnergy,
  }) : features = List<double>.unmodifiable(features);

  final List<double> features;
  final bool leftPresent;
  final bool rightPresent;
  final bool poseValid;
  final double motionEnergy;

  bool get hasAnyHand => leftPresent || rightPresent;
}

/// Extracts `isl-multimodal-holistic-v1` (115 floats) matching Python's
/// `neurosense_isl.multimodal_features.extract_multimodal_frame`.
///
/// Layout:
/// - `[0..92]`  : `isl-bimanual-static-v1` (93 floats, rotated upright, unmirrored)
/// - `[93..110]`: 9 upper-body pose points normalized to shoulder midpoint & span
/// - `[111]`    : `poseValid` mask (`1.0` or `0.0`)
/// - `[112]`    : `leftHandToHeadDist` (`0.0` if missing)
/// - `[113]`    : `rightHandToHeadDist` (`0.0` if missing)
/// - `[114]`    : `bimanualMotionEnergy` (`[0.0, 1.0]`)
class MultimodalSignFeatureExtractor {
  const MultimodalSignFeatureExtractor({
    this.bimanualExtractor = const BimanualFeatureExtractor(),
  });

  static const String schemaVersion = 'isl-multimodal-holistic-v1';
  static const int poseLandmarkCount = 9;
  static const int poseFeatureDim = poseLandmarkCount * 2; // 18
  static const int linguisticSpatialDim = 4;
  static const int featureDim =
      BimanualFeatureExtractor.featureDim + poseFeatureDim + linguisticSpatialDim; // 115

  final BimanualFeatureExtractor bimanualExtractor;

  MultimodalFrameResult? extract(
    List<HandObservation> hands, {
    UpperBodyPoseObservation? pose,
    int rotationDegrees = 0,
    List<double>? previousBimanualFeatures,
    double minPoseVisibility = 0.25,
  }) {
    final bimanual = bimanualExtractor.extract(
      hands,
      rotationDegrees: rotationDegrees,
    );
    if (bimanual == null) return null;

    final features = <double>[...bimanual.features];
    final poseFeatures = List<double>.filled(poseFeatureDim, 0.0);
    var poseValid = false;
    Offset? noseUpright;

    if (pose != null && pose.points.length == poseLandmarkCount) {
      final rotatedPose = <Offset>[];
      var finitePose = true;
      for (final pt in pose.points) {
        if (!pt.dx.isFinite || !pt.dy.isFinite) {
          finitePose = false;
          break;
        }
        final (rx, ry) = rotateNormalizedPoint(
          pt.dx,
          pt.dy,
          rotationDegrees,
          mirror: false,
        );
        if (!rx.isFinite || !ry.isFinite) {
          finitePose = false;
          break;
        }
        rotatedPose.add(Offset(rx, ry));
      }

      if (finitePose) {
        var visOk = true;
        final vis = pose.visibility;
        if (vis != null && vis.length == poseLandmarkCount) {
          if (vis[0] < minPoseVisibility ||
              vis[1] < minPoseVisibility ||
              vis[2] < minPoseVisibility) {
            visOk = false;
          }
        }

        if (visOk) {
          noseUpright = rotatedPose[0];
          final lShoulder = rotatedPose[1];
          final rShoulder = rotatedPose[2];
          final midX = 0.5 * (lShoulder.dx + rShoulder.dx);
          final midY = 0.5 * (lShoulder.dy + rShoulder.dy);
          final shoulderSpan = math.sqrt(
            math.pow(rShoulder.dx - lShoulder.dx, 2) +
                math.pow(rShoulder.dy - lShoulder.dy, 2),
          );
          final scale = shoulderSpan < 0.05 ? 0.05 : shoulderSpan;

          for (var i = 0; i < poseLandmarkCount; i++) {
            final pointVisible = vis == null ||
                vis.length != poseLandmarkCount ||
                vis[i] >= minPoseVisibility;
            if (pointVisible) {
              poseFeatures[i * 2] = (rotatedPose[i].dx - midX) / scale;
              poseFeatures[i * 2 + 1] = (rotatedPose[i].dy - midY) / scale;
            }
          }
          poseValid = true;
        }
      }
    }

    features.addAll(poseFeatures);
    features.add(poseValid ? 1.0 : 0.0);

    var leftToHead = 0.0;
    var rightToHead = 0.0;
    if (poseValid && noseUpright != null) {
      if (bimanual.leftPresent) {
        leftToHead = math.sqrt(
          math.pow(bimanual.features[0] - noseUpright.dx, 2) +
              math.pow(bimanual.features[1] - noseUpright.dy, 2),
        );
      }
      if (bimanual.rightPresent) {
        rightToHead = math.sqrt(
          math.pow(bimanual.features[42] - noseUpright.dx, 2) +
              math.pow(bimanual.features[43] - noseUpright.dy, 2),
        );
      }
    }

    var motionEnergy = 0.0;
    if (previousBimanualFeatures != null &&
        previousBimanualFeatures.length >= BimanualFeatureExtractor.featureDim) {
      var deltaSum = 0.0;
      var deltaCount = 0;
      if (bimanual.leftPresent && previousBimanualFeatures[84] > 0.5) {
        deltaSum += math.sqrt(
          math.pow(bimanual.features[0] - previousBimanualFeatures[0], 2) +
              math.pow(bimanual.features[1] - previousBimanualFeatures[1], 2),
        );
        deltaCount++;
      }
      if (bimanual.rightPresent && previousBimanualFeatures[85] > 0.5) {
        deltaSum += math.sqrt(
          math.pow(bimanual.features[42] - previousBimanualFeatures[42], 2) +
              math.pow(bimanual.features[43] - previousBimanualFeatures[43], 2),
        );
        deltaCount++;
      }
      if (deltaCount > 0) {
        motionEnergy = (deltaSum / deltaCount).clamp(0.0, 1.0);
      }
    }

    features.add(leftToHead);
    features.add(rightToHead);
    features.add(motionEnergy);

    return MultimodalFrameResult(
      features: features,
      leftPresent: bimanual.leftPresent,
      rightPresent: bimanual.rightPresent,
      poseValid: poseValid,
      motionEnergy: motionEnergy,
    );
  }
}
