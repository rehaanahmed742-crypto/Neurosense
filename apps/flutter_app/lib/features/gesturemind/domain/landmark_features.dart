import 'package:mediapipe_vision/mediapipe_vision.dart';

import '../presentation/preview_transform.dart';

/// Flattens MediaPipe's 21 normalized hand landmarks into the 42-dimensional
/// feature vector the trained model expects:
/// `[x0, y0, x1, y1, ..., x20, y20]` in MediaPipe landmark order.
///
/// Applies [rotationDegrees] clockwise rotation (and optional horizontal
/// [mirror]) using [rotateNormalizedPoint] so sensor-space landmarks match
/// upright HaGRIDv2 training coordinates.
///
/// Returns `null` when the hand does not have exactly 21 landmarks or any
/// coordinate is not finite.
List<double>? flattenHandLandmarks(
  List<NormalizedLandmark> hand, {
  int rotationDegrees = 0,
  bool mirror = false,
}) {
  if (hand.length != 21) return null;
  final features = <double>[];
  for (final landmark in hand) {
    final x = landmark.x;
    final y = landmark.y;
    if (!x.isFinite || !y.isFinite) return null;
    final (rx, ry) = rotateNormalizedPoint(
      x,
      y,
      rotationDegrees,
      mirror: mirror,
    );
    features.add(rx);
    features.add(ry);
  }
  return features;
}
