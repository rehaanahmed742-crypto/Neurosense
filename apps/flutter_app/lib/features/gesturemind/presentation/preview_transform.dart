import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Clockwise rotation, in degrees, that stands a delivered camera frame
/// upright for the current device orientation.
int uprightRotationDegrees({
  required int sensorOrientation,
  required bool isFrontCamera,
  required DeviceOrientation deviceOrientation,
}) {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    final portrait = deviceOrientation == DeviceOrientation.portraitUp ||
        deviceOrientation == DeviceOrientation.portraitDown;
    if (!portrait) return 0;
    return sensorOrientation == 90 || sensorOrientation == 270
        ? sensorOrientation
        : 0;
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    final deviceRotation = switch (deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final total = isFrontCamera
        ? (sensorOrientation + deviceRotation) % 360
        : (sensorOrientation - deviceRotation + 360) % 360;
    return total == 90 || total == 180 || total == 270 ? total : 0;
  }
  return 0;
}

/// Android mirrors the front-facing preview but not the delivered buffer.
bool previewIsMirrored({required bool isFrontCamera}) =>
    defaultTargetPlatform == TargetPlatform.android && isFrontCamera;

/// Aspect ratio of the box the preview occupies, inverted in portrait.
double previewAspectRatio(double cameraAspectRatio, DeviceOrientation deviceOrientation) {
  final portrait = deviceOrientation == DeviceOrientation.portraitUp ||
      deviceOrientation == DeviceOrientation.portraitDown;
  if (cameraAspectRatio == 0) return 1;
  return portrait ? 1 / cameraAspectRatio : cameraAspectRatio;
}

/// Rotates a normalized `[0, 1]` point clockwise by [rotationDegrees]
/// (expected to be a multiple of 90) and optionally mirrors horizontally
/// in the upright frame.
(double, double) rotateNormalizedPoint(
  double x,
  double y,
  int rotationDegrees, {
  bool mirror = false,
}) {
  final quarterTurns = ((rotationDegrees ~/ 90) % 4 + 4) % 4;
  final (rotatedX, rotatedY) = switch (quarterTurns) {
    1 => (1 - y, x),
    2 => (1 - x, 1 - y),
    3 => (y, 1 - x),
    _ => (x, y),
  };
  return (mirror ? 1 - rotatedX : rotatedX, rotatedY);
}

/// Maps normalized landmark coordinates onto the preview box, applying the
/// same rotation and mirroring the preview applies.
class PreviewTransform {
  const PreviewTransform({
    required this.quarterTurns,
    required this.mirror,
    required this.uprightSize,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  });

  factory PreviewTransform.fit({
    required Size frameSize,
    required int rotationDegrees,
    required Size viewSize,
    required bool mirror,
  }) {
    final quarterTurns = ((rotationDegrees ~/ 90) % 4 + 4) % 4;
    final upright = quarterTurns.isOdd
        ? Size(frameSize.height, frameSize.width)
        : frameSize;
    final double scale;
    var offsetX = 0.0;
    var offsetY = 0.0;
    if (upright.isEmpty || viewSize.isEmpty) {
      scale = 1;
    } else if (upright.width / upright.height > viewSize.width / viewSize.height) {
      scale = viewSize.height / upright.height;
      offsetX = (viewSize.width - upright.width * scale) / 2;
    } else {
      scale = viewSize.width / upright.width;
      offsetY = (viewSize.height - upright.height * scale) / 2;
    }
    return PreviewTransform(
      quarterTurns: quarterTurns,
      mirror: mirror,
      uprightSize: upright,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  final int quarterTurns;
  final bool mirror;
  final Size uprightSize;
  final double scale;
  final double offsetX;
  final double offsetY;

  /// The rectangle the camera preview occupies inside the view box, using the
  /// same cover-fit arithmetic as landmark mapping.
  Rect previewRect(Size viewSize) => Rect.fromLTWH(
        offsetX,
        offsetY,
        uprightSize.width * scale,
        uprightSize.height * scale,
      );

  Offset map(double x, double y) {
    final (rotatedX, rotatedY) = rotateNormalizedPoint(x, y, quarterTurns * 90);
    return mapUpright(rotatedX, rotatedY);
  }

  Offset mapUpright(double x, double y) => Offset(
        (mirror ? 1 - x : x) * uprightSize.width * scale + offsetX,
        y * uprightSize.height * scale + offsetY,
      );
}
