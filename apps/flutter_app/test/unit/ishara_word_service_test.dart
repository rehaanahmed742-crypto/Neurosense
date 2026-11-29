import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/ishara_word_service.dart';

IsharaFrame frame({double scale = 1.0}) {
  final pose = Float32List(33 * 4);
  void setPose(int i, double x, double y) {
    pose[i * 4] = 0.5 + (x - 0.5) * scale;
    pose[i * 4 + 1] = 0.5 + (y - 0.5) * scale;
    pose[i * 4 + 3] = 1.0;
  }

  setPose(0, 0.5, 0.4);
  setPose(11, 0.4, 0.5);
  setPose(12, 0.6, 0.5);
  setPose(13, 0.3, 0.6);
  setPose(14, 0.7, 0.6);
  setPose(15, 0.32, 0.55);
  setPose(16, 0.68, 0.55);
  setPose(23, 0.45, 0.75);
  setPose(24, 0.55, 0.75);
  final hand = Float32List(21 * 3);
  for (var j = 0; j < 21; j++) {
    hand[j * 3] = 0.5 + (0.35 + j * 0.002 - 0.5) * scale;
    hand[j * 3 + 1] = 0.5 + (0.45 + j * 0.002 - 0.5) * scale;
  }
  return IsharaFrame(
    pose: pose,
    left: hand,
    right: Float32List(21 * 3),
    mask: Float32List.fromList([1.0, 0.0]),
  );
}

void main() {
  test('builds a 64 x 478 finite tensor from landmark frames', () {
    final input = IsharaWordService().buildInput([frame(), frame(scale: 1.01)], 1.0);
    expect(input.length, 64 * 478);
    expect(input.every((value) => value.isFinite), isTrue);
  });

  test('shoulder-normalised pose features are camera-distance invariant', () {
    final service = IsharaWordService();
    final near = service.buildInput([frame(scale: 1.0)], 1.0);
    final far = service.buildInput([frame(scale: 2.0)], 1.0);
    // First 27 values are the 9 pose points normalised to shoulder origin/span.
    for (var i = 0; i < 27; i++) {
      expect(near[i], closeTo(far[i], 1e-4));
    }
  });

  test('single frame is resampled to the full window', () {
    final input = IsharaWordService().buildInput([frame()], 1.0);
    for (var t = 1; t < 64; t++) {
      for (var c = 0; c < 239; c++) {
        expect(input[t * 478 + c], closeTo(input[c], 1e-5));
      }
    }
  });
}
