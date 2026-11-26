import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/biosense/data/audio_features.dart';

void main() {
  group('Dart audio features', () {
    test('matches the Python trainer on the synthetic parity fixture', () {
      final bytes = File('test/fixtures/test_audio.wav').readAsBytesSync();
      final expected = (jsonDecode(
            File('test/fixtures/audio_features.json').readAsStringSync(),
          )['features'] as List)
          .map((value) => (value as num).toDouble())
          .toList();
      final actual = wavBytesToFeatures(Uint8List.fromList(bytes));
      expect(actual.length, 26);
      for (var i = 0; i < 26; i++) {
        expect(
          (actual[i] - expected[i]).abs(),
          lessThanOrEqualTo(1e-5),
          reason: 'feature $i: ${actual[i]} vs ${expected[i]}',
        );
      }
    });

    test('rejects data that is not a WAV file', () {
      expect(
        () => wavBytesToFeatures(Uint8List.fromList([1, 2, 3, 4, 5])),
        throwsA(isA<AudioFeatureException>()),
      );
    });
  });
}
