import 'dart:math' as math;
import 'dart:ui';

import 'package:mediapipe_vision/mediapipe_vision.dart';

import '../presentation/preview_transform.dart';

/// Canonical handedness slot for bimanual landmark ordering.
enum HandednessSlot { left, right, unknown }

/// A single detected hand's 2D normalized coordinates and reported handedness.
class HandObservation {
  const HandObservation({
    required this.handedness,
    required this.points,
  });

  /// Builds a [HandObservation] from MediaPipe's normalized landmarks and
  /// handedness category label (e.g. `'Left'`, `'Right'`).
  factory HandObservation.fromMediaPipe(
    List<NormalizedLandmark> landmarks,
    String? categoryName,
  ) {
    return HandObservation(
      handedness: parseHandedness(categoryName),
      points: [
        for (final landmark in landmarks) Offset(landmark.x, landmark.y),
      ],
    );
  }

  final HandednessSlot handedness;
  final List<Offset> points;

  /// Parses MediaPipe's handedness category string into a [HandednessSlot].
  static HandednessSlot parseHandedness(String? categoryName) {
    final normalized = categoryName?.trim().toLowerCase();
    return switch (normalized) {
      'left' => HandednessSlot.left,
      'right' => HandednessSlot.right,
      _ => HandednessSlot.unknown,
    };
  }

  /// Extracts [HandObservation] entries from a MediaPipe [HandLandmarkerResult].
  static List<HandObservation> fromResult(HandLandmarkerResult result) {
    final observations = <HandObservation>[];
    for (var i = 0; i < result.handLandmarks.length; i++) {
      final categoryName =
          i < result.handedness.length && result.handedness[i].isNotEmpty
              ? result.handedness[i].first.categoryName
              : null;
      observations.add(
        HandObservation.fromMediaPipe(result.handLandmarks[i], categoryName),
      );
    }
    return observations;
  }
}

/// Extracted bimanual frame features and canonically ordered upright points.
class BimanualFrameResult {
  BimanualFrameResult({
    required List<double> features,
    required this.leftPresent,
    required this.rightPresent,
    List<Offset>? leftPoints,
    List<Offset>? rightPoints,
  })  : features = List<double>.unmodifiable(features),
        leftPoints =
            leftPoints == null ? null : List<Offset>.unmodifiable(leftPoints),
        rightPoints =
            rightPoints == null ? null : List<Offset>.unmodifiable(rightPoints);

  final List<double> features;
  final bool leftPresent;
  final bool rightPresent;
  final List<Offset>? leftPoints;
  final List<Offset>? rightPoints;

  bool get bothPresent => leftPresent && rightPresent;
  bool get hasAnyHand => leftPresent || rightPresent;
}

class _RotatedHand {
  const _RotatedHand({
    required this.handedness,
    required this.points,
    required this.originalIndex,
  });

  final HandednessSlot handedness;
  final List<Offset> points;
  final int originalIndex;

  double get wristX => points[0].dx;
  double get wristY => points[0].dy;
}

/// Extracts `isl-bimanual-static-v1` (93-float) features from 0–2 hands.
///
/// Coordinates are rotated into upright display space using
/// [rotateNormalizedPoint] with `mirror: false` so handedness and asymmetric
/// two-hand geometry are never silently inverted.
class BimanualFeatureExtractor {
  const BimanualFeatureExtractor();

  static const String schemaVersion = 'isl-bimanual-static-v1';
  static const int featureDim = 93;
  static const int landmarksPerHand = 21;

  /// Extracts a [BimanualFrameResult] from [hands], or returns `null` if any
  /// provided hand observation does not contain exactly 21 finite `(x, y)`
  /// coordinates.
  BimanualFrameResult? extract(
    List<HandObservation> hands, {
    int rotationDegrees = 0,
  }) {
    if (hands.isEmpty) {
      return BimanualFrameResult(
        features: List<double>.filled(featureDim, 0.0),
        leftPresent: false,
        rightPresent: false,
      );
    }

    final rotatedHands = <_RotatedHand>[];
    for (var i = 0; i < hands.length; i++) {
      final hand = hands[i];
      if (hand.points.length != landmarksPerHand) return null;

      final rotatedPoints = <Offset>[];
      for (final point in hand.points) {
        if (!point.dx.isFinite || !point.dy.isFinite) return null;
        final (rx, ry) = rotateNormalizedPoint(
          point.dx,
          point.dy,
          rotationDegrees,
          mirror: false,
        );
        if (!rx.isFinite || !ry.isFinite) return null;
        rotatedPoints.add(Offset(rx, ry));
      }
      rotatedHands.add(
        _RotatedHand(
          handedness: hand.handedness,
          points: rotatedPoints,
          originalIndex: i,
        ),
      );
    }

    final explicitLeft = <_RotatedHand>[];
    final explicitRight = <_RotatedHand>[];
    final unknowns = <_RotatedHand>[];
    for (final hand in rotatedHands) {
      switch (hand.handedness) {
        case HandednessSlot.left:
          explicitLeft.add(hand);
        case HandednessSlot.right:
          explicitRight.add(hand);
        case HandednessSlot.unknown:
          unknowns.add(hand);
      }
    }

    _RotatedHand? leftSlot;
    _RotatedHand? rightSlot;
    final unassigned = <_RotatedHand>[...unknowns];

    if (explicitLeft.length == 1) {
      leftSlot = explicitLeft.first;
    } else if (explicitLeft.length > 1) {
      unassigned.addAll(explicitLeft);
    }

    if (explicitRight.length == 1) {
      rightSlot = explicitRight.first;
    } else if (explicitRight.length > 1) {
      unassigned.addAll(explicitRight);
    }

    if (unassigned.isNotEmpty) {
      // Match Python training parity exactly: (wrist_x, wrist_y, original_index).
      // Without the wrist_y tie-break, equal-X hands at different heights can
      // swap left/right slots and invert the sign's meaning.
      unassigned.sort((a, b) {
        final cmpX = a.wristX.compareTo(b.wristX);
        if (cmpX != 0) return cmpX;
        final cmpY = a.wristY.compareTo(b.wristY);
        if (cmpY != 0) return cmpY;
        return a.originalIndex.compareTo(b.originalIndex);
      });
      for (final hand in unassigned) {
        if (leftSlot == null) {
          leftSlot = hand;
        } else if (rightSlot == null) {
          rightSlot = hand;
        } else {
          break;
        }
      }
    }

    final features = List<double>.filled(featureDim, 0.0);
    if (leftSlot != null) {
      _writeHandCoordinates(features, 0, leftSlot.points);
    }
    if (rightSlot != null) {
      _writeHandCoordinates(features, landmarksPerHand * 2, rightSlot.points);
    }

    final leftPresent = leftSlot != null;
    final rightPresent = rightSlot != null;
    features[84] = leftPresent ? 1.0 : 0.0;
    features[85] = rightPresent ? 1.0 : 0.0;

    if (leftSlot != null && rightSlot != null) {
      final dx = rightSlot.points[0].dx - leftSlot.points[0].dx;
      final dy = rightSlot.points[0].dy - leftSlot.points[0].dy;
      features[86] = dx;
      features[87] = dy;
      features[88] = _hypot(dx, dy);
    }

    if (leftSlot != null) {
      features[89] = _distance(leftSlot.points[0], leftSlot.points[9]);
      features[91] = _distance(leftSlot.points[4], leftSlot.points[8]);
    }
    if (rightSlot != null) {
      features[90] = _distance(rightSlot.points[0], rightSlot.points[9]);
      features[92] = _distance(rightSlot.points[4], rightSlot.points[8]);
    }

    return BimanualFrameResult(
      features: features,
      leftPresent: leftPresent,
      rightPresent: rightPresent,
      leftPoints: leftSlot?.points,
      rightPoints: rightSlot?.points,
    );
  }

  /// Convenience wrapper that extracts bimanual features directly from a
  /// MediaPipe [HandLandmarkerResult].
  BimanualFrameResult? extractFromResult(
    HandLandmarkerResult result, {
    int rotationDegrees = 0,
  }) {
    return extract(
      HandObservation.fromResult(result),
      rotationDegrees: rotationDegrees,
    );
  }

  static void _writeHandCoordinates(
    List<double> target,
    int offset,
    List<Offset> points,
  ) {
    for (var i = 0; i < landmarksPerHand; i++) {
      target[offset + i * 2] = points[i].dx;
      target[offset + i * 2 + 1] = points[i].dy;
    }
  }

  static double _distance(Offset a, Offset b) =>
      _hypot(b.dx - a.dx, b.dy - a.dy);

  static double _hypot(double dx, double dy) {
    final ax = dx.abs();
    final ay = dy.abs();
    final maxVal = math.max(ax, ay);
    if (maxVal == 0.0) return 0.0;
    final minVal = math.min(ax, ay);
    final ratio = minVal / maxVal;
    return maxVal * math.sqrt(1.0 + ratio * ratio);
  }
}
