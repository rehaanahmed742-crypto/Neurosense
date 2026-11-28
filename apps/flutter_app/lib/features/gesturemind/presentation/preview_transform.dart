import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How the camera preview and its aligned overlays fit inside the viewport.
enum PreviewFitMode {
  /// Preserves the entire camera field of view with zero cropping (ideal for
  /// two-handed ISL/ASL signing where edge hands must remain visible).
  contain,

  /// Scales to fill the viewport while preserving aspect ratio (may crop edges).
  cover,
}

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
double previewAspectRatio(
  double cameraAspectRatio,
  DeviceOrientation deviceOrientation,
) {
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

/// Single authoritative coordinate transform shared by CameraPreview, hand
/// landmark overlays, bounding regions, and framing guides.
@immutable
class PreviewTransform {
  const PreviewTransform({
    required this.quarterTurns,
    required this.mirror,
    required this.uprightSize,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
    this.fitMode = PreviewFitMode.cover,
  });

  factory PreviewTransform.fit({
    required Size frameSize,
    required int rotationDegrees,
    required Size viewSize,
    required bool mirror,
    PreviewFitMode fitMode = PreviewFitMode.cover,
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
    } else {
      final frameAspect = upright.width / upright.height;
      final viewAspect = viewSize.width / viewSize.height;
      final useHeightScale = fitMode == PreviewFitMode.cover
          ? frameAspect > viewAspect
          : frameAspect < viewAspect;
      if (useHeightScale) {
        scale = viewSize.height / upright.height;
        offsetX = (viewSize.width - upright.width * scale) / 2;
      } else {
        scale = viewSize.width / upright.width;
        offsetY = (viewSize.height - upright.height * scale) / 2;
      }
    }
    return PreviewTransform(
      quarterTurns: quarterTurns,
      mirror: mirror,
      uprightSize: upright,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
      fitMode: fitMode,
    );
  }

  final int quarterTurns;
  final bool mirror;
  final Size uprightSize;
  final double scale;
  final double offsetX;
  final double offsetY;
  final PreviewFitMode fitMode;

  /// The rectangle the camera preview occupies inside the view box, using the
  /// exact same contain/cover arithmetic as landmark mapping.
  Rect previewRect(Size viewSize) => Rect.fromLTWH(
        offsetX,
        offsetY,
        uprightSize.width * scale,
        uprightSize.height * scale,
      );

  /// Maps a sensor-space normalized `[0, 1]` point through rotation + optional
  /// front-camera mirroring + preview scale/offset into widget coordinates.
  Offset map(double x, double y) {
    final (rotatedX, rotatedY) = rotateNormalizedPoint(x, y, quarterTurns * 90);
    return mapUpright(rotatedX, rotatedY);
  }

  /// Maps an already-upright normalized `[0, 1]` point (with optional mirroring)
  /// into widget coordinates.
  Offset mapUpright(double x, double y) => Offset(
        (mirror ? 1 - x : x) * uprightSize.width * scale + offsetX,
        y * uprightSize.height * scale + offsetY,
      );

  /// Maps an upright normalized `[0, 1]` bounding rectangle into widget space.
  Rect mapUprightRect(Rect normalizedRect) {
    final p1 = mapUpright(normalizedRect.left, normalizedRect.top);
    final p2 = mapUpright(normalizedRect.right, normalizedRect.bottom);
    return Rect.fromLTRB(
      p1.dx < p2.dx ? p1.dx : p2.dx,
      p1.dy < p2.dy ? p1.dy : p2.dy,
      p1.dx > p2.dx ? p1.dx : p2.dx,
      p1.dy > p2.dy ? p1.dy : p2.dy,
    );
  }

  /// Returns a centered signing framing guide rectangle clipped to [viewSize].
  Rect framingGuideRect(Size viewSize, {bool bimanual = false}) {
    final normalized = bimanual
        ? const Rect.fromLTRB(0.08, 0.14, 0.92, 0.88)
        : const Rect.fromLTRB(0.16, 0.16, 0.84, 0.86);
    final mapped = mapUprightRect(normalized);
    final viewport = Offset.zero & viewSize;
    final clipped = mapped.intersect(viewport);
    return clipped.isEmpty ? mapped : clipped;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PreviewTransform &&
            other.quarterTurns == quarterTurns &&
            other.mirror == mirror &&
            other.uprightSize == uprightSize &&
            other.scale == scale &&
            other.offsetX == offsetX &&
            other.offsetY == offsetY &&
            other.fitMode == fitMode);
  }

  @override
  int get hashCode => Object.hash(
        quarterTurns,
        mirror,
        uprightSize,
        scale,
        offsetX,
        offsetY,
        fitMode,
      );
}
