import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'package:neurosense_x/features/gesturemind/domain/landmark_features.dart';

List<NormalizedLandmark> hand({double Function(int i)? x, double Function(int i)? y}) {
  return [
    for (var i = 0; i < 21; i++)
      NormalizedLandmark(x: x?.call(i) ?? (i * 0.01), y: y?.call(i) ?? (i * 0.02), z: 0.0),
  ];
}

void main() {
  group('flattenHandLandmarks', () {
    test('flattens 21 landmarks to 42 features in MediaPipe order', () {
      final features = flattenHandLandmarks(hand(x: (i) => i * 1.0, y: (i) => i * 10.0));
      expect(features, isNotNull);
      expect(features!.length, 42);
      expect(features.sublist(0, 4), [0.0, 0.0, 1.0, 10.0]);
      expect(features.sublist(40, 42), [20.0, 200.0]);
    });

    test('rejects a hand with 20 landmarks', () {
      final short = hand().sublist(0, 20);
      expect(flattenHandLandmarks(short), isNull);
    });

    test('rejects NaN coordinates', () {
      final broken = hand();
      broken[4] = NormalizedLandmark(x: double.nan, y: 0.5, z: 0.0);
      expect(flattenHandLandmarks(broken), isNull);
    });

    test('rejects infinity coordinates', () {
      final broken = hand();
      broken[7] = NormalizedLandmark(x: 0.5, y: double.infinity, z: 0.0);
      expect(flattenHandLandmarks(broken), isNull);
    });
  });
}
