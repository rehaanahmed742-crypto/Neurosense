import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/gesturemind/presentation/preview_transform.dart';

void main() {
  const frameSize = Size(200, 100); // 2:1 landscape sensor image
  const viewSize = Size(400, 200); // same 2:1 aspect box

  test('rotation of 90 degrees swaps upright dimensions', () {
    final transform = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: 90,
      viewSize: viewSize,
      mirror: false,
    );
    expect(transform.uprightSize, const Size(100, 200));
  });

  test('centre of the frame maps to the centre of the view', () {
    final transform = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: 90,
      viewSize: viewSize,
      mirror: false,
    );
    final mapped = transform.map(0.5, 0.5);
    expect(mapped.dx, closeTo(viewSize.width / 2, 1e-9));
    expect(mapped.dy, closeTo(viewSize.height / 2, 1e-9));
  });

  test('mirror flips x but not y', () {
    final normal = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: 0,
      viewSize: viewSize,
      mirror: false,
    );
    final mirrored = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: 0,
      viewSize: viewSize,
      mirror: true,
    );
    final a = normal.map(0.0, 0.0);
    final b = mirrored.map(0.0, 0.0);
    expect(a.dx, 0.0);
    expect(b.dx, viewSize.width);
    expect(b.dy, a.dy);
  });

  test('previewRect uses the same cover-fit as landmark mapping', () {
    final transform = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: 0,
      viewSize: viewSize,
      mirror: false,
    );
    expect(
      transform.previewRect(viewSize),
      Rect.fromLTWH(0, 0, viewSize.width, viewSize.height),
    );
  });

  test('preview aspect ratio inverts in portrait', () {
    expect(previewAspectRatio(1.5, DeviceOrientation.portraitUp), closeTo(1 / 1.5, 1e-9));
    expect(previewAspectRatio(1.5, DeviceOrientation.landscapeLeft), closeTo(1.5, 1e-9));
  });

  test('rotateNormalizedPoint handles 0, 90, 180, 270 and mirroring consistently with PreviewTransform', () {
    expect(rotateNormalizedPoint(0.2, 0.3, 0), (0.2, 0.3));
    final (x90, y90) = rotateNormalizedPoint(0.2, 0.3, 90);
    expect(x90, closeTo(0.7, 1e-9));
    expect(y90, closeTo(0.2, 1e-9));

    final (x180, y180) = rotateNormalizedPoint(0.2, 0.3, 180);
    expect(x180, closeTo(0.8, 1e-9));
    expect(y180, closeTo(0.7, 1e-9));

    final (x270, y270) = rotateNormalizedPoint(0.2, 0.3, 270);
    expect(x270, closeTo(0.3, 1e-9));
    expect(y270, closeTo(0.8, 1e-9));

    final (xm, ym) = rotateNormalizedPoint(0.2, 0.3, 270, mirror: true);
    expect(xm, closeTo(0.7, 1e-9));
    expect(ym, closeTo(0.8, 1e-9));

    final transform = PreviewTransform.fit(
      frameSize: const Size(200, 100),
      rotationDegrees: 270,
      viewSize: const Size(100, 200),
      mirror: true,
    );
    final mapped = transform.map(0.2, 0.3);
    expect(mapped.dx, closeTo(xm * 100, 1e-9));
    expect(mapped.dy, closeTo(ym * 200, 1e-9));
  });

  test('contain vs cover fit modes compute accurate rects and preserve aspect ratio', () {
    // Portrait upright frame 480x640 (0.75) inside wide box 400x200 (2.0).
    final contain = PreviewTransform.fit(
      frameSize: const Size(640, 480),
      rotationDegrees: 90,
      viewSize: const Size(400, 200),
      mirror: false,
      fitMode: PreviewFitMode.contain,
    );
    final containRect = contain.previewRect(const Size(400, 200));
    expect(containRect.height, closeTo(200, 1e-6));
    expect(containRect.width, closeTo(150, 1e-6));
    expect(containRect.left, closeTo(125, 1e-6));
    expect(containRect.top, closeTo(0, 1e-6));

    final cover = PreviewTransform.fit(
      frameSize: const Size(640, 480),
      rotationDegrees: 90,
      viewSize: const Size(400, 200),
      mirror: false,
      fitMode: PreviewFitMode.cover,
    );
    final coverRect = cover.previewRect(const Size(400, 200));
    expect(coverRect.width, closeTo(400, 1e-6));
    expect(coverRect.height, closeTo(400 * 640 / 480, 1e-6));
    expect(coverRect.top, lessThan(0));
  });

  test('uprightRotationDegrees covers portrait, landscape, front, and rear cameras on Android', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      expect(
        uprightRotationDegrees(
          sensorOrientation: 270,
          isFrontCamera: true,
          deviceOrientation: DeviceOrientation.portraitUp,
        ),
        270,
      );
      expect(
        uprightRotationDegrees(
          sensorOrientation: 270,
          isFrontCamera: true,
          deviceOrientation: DeviceOrientation.landscapeLeft,
        ),
        0,
      );
      expect(
        uprightRotationDegrees(
          sensorOrientation: 90,
          isFrontCamera: false,
          deviceOrientation: DeviceOrientation.portraitUp,
        ),
        90,
      );
      expect(
        uprightRotationDegrees(
          sensorOrientation: 90,
          isFrontCamera: false,
          deviceOrientation: DeviceOrientation.landscapeLeft,
        ),
        0,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('PreviewTransform value equality and framingGuideRect remain aligned', () {
    final a = PreviewTransform.fit(
      frameSize: const Size(640, 480),
      rotationDegrees: 90,
      viewSize: const Size(360, 480),
      mirror: true,
      fitMode: PreviewFitMode.contain,
    );
    final b = PreviewTransform.fit(
      frameSize: const Size(640, 480),
      rotationDegrees: 90,
      viewSize: const Size(360, 480),
      mirror: true,
      fitMode: PreviewFitMode.contain,
    );
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));

    final guide = a.framingGuideRect(const Size(360, 480), bimanual: true);
    expect(guide.left, greaterThanOrEqualTo(0));
    expect(guide.right, lessThanOrEqualTo(360));
    expect(guide.top, greaterThanOrEqualTo(0));
    expect(guide.bottom, lessThanOrEqualTo(480));
  });
}
