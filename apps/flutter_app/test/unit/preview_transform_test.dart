import 'dart:ui';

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
}
