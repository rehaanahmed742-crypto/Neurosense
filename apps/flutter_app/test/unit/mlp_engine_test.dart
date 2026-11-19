import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';

String repoPath(String relative) =>
    File('${Directory.current.path}/../../$relative').absolute.path;

Map<String, dynamic> loadJsonFile(String relative) =>
    Map<String, dynamic>.from(
      jsonDecode(File(repoPath(relative)).readAsStringSync()) as Map,
    );

void main() {
  group('manifest parsing', () {
    test('loads the real trained HaGRIDv2 manifest', () {
      final model = parseManifestString(
        File(repoPath('models/manifests/hagridv2-singlehand-mlp-v1.json'))
            .readAsStringSync(),
      );
      expect(model.inputSize, 42);
      expect(model.layers.length, 3);
      expect(model.layers[0].units, 32);
      expect(model.layers[1].units, 16);
      expect(model.layers[2].units, 11);
      expect(model.outputActivation, 'softmax');
      expect(
        model.labels,
        ['call', 'fist', 'four', 'like', 'no_gesture', 'ok', 'one', 'palm', 'stop', 'three', 'two_up'],
      );
      expect(model.mean.length, 42);
      expect(model.standardDeviation.length, 42);
    });

    test('rejects an unsupported format version', () {
      final data = loadJsonFile('tests/fixtures/model_parity.json');
      data['format_version'] = 99;
      expect(() => parseManifest(data), throwsA(isA<ManifestFormatException>()));
    });

    test('rejects features of the wrong dimensionality', () {
      final model = parseManifestString(
        File(repoPath('models/manifests/hagridv2-singlehand-mlp-v1.json')).readAsStringSync(),
      );
      final engine = MlpEngine(model);
      expect(() => engine.predict(List<double>.filled(41, 0.0)),
          throwsA(isA<ManifestFormatException>()));
    });

    test('rejects NaN features', () {
      final model = parseManifestString(
        File(repoPath('models/manifests/hagridv2-singlehand-mlp-v1.json')).readAsStringSync(),
      );
      final engine = MlpEngine(model);
      final features = List<double>.filled(42, 0.0);
      features[3] = double.nan;
      expect(() => engine.predict(features),
          throwsA(isA<ManifestFormatException>()));
    });

    test('rejects inconsistent layer weights', () {
      final data = loadJsonFile('tests/fixtures/model_parity.json');
      (data['layers'] as List)[0]['weights'] = [
        [1.0, 2.0],
        [3.0],
      ];
      expect(() => parseManifest(data), throwsA(isA<ManifestFormatException>()));
    });
  });

  group('cross-language parity on the shared fixture', () {
    late ManifestModel model;
    late List<List<double>> inputs;
    late List<List<double>> expected;

    setUp(() {
      model = parseManifestString(
        File(repoPath('tests/fixtures/model_parity.json')).readAsStringSync(),
      );
      inputs = [
        for (final row in loadJsonFile('tests/fixtures/inputs_parity.json')['inputs'] as List)
          [for (final value in row as List) (value as num).toDouble()],
      ];
      expected = [
        for (final row in loadJsonFile('tests/fixtures/expected_parity.json')['predictions'] as List)
          [for (final value in row as List) (value as num).toDouble()],
      ];
    });

    test('Dart, Python, C++ and JavaScript produce the same probabilities', () {
      final engine = MlpEngine(model);
      final actual = [for (final input in inputs) engine.predict(input)];
      for (var i = 0; i < expected.length; i++) {
        for (var j = 0; j < expected[i].length; j++) {
          expect(
            (actual[i][j] - expected[i][j]).abs(),
            lessThanOrEqualTo(1e-9),
            reason: 'row $i col $j',
          );
        }
      }
    });

    test('softmax probabilities sum to one', () {
      final engine = MlpEngine(model);
      for (final input in inputs) {
        final total = engine.predict(input).fold<double>(0.0, (a, b) => a + b);
        expect(total, closeTo(1.0, 1e-12));
      }
    });

    test('argmax matches the fixture classes', () {
      final engine = MlpEngine(model);
      final winners = [
        for (final input in inputs)
          () {
            final out = engine.predict(input);
            var best = 0;
            for (var i = 1; i < out.length; i++) {
              if (out[i] > out[best]) best = i;
            }
            return model.labels[best];
          }(),
      ];
      expect(winners, ['class_a', 'class_b', 'class_a']);
    });
  });

  group('classification and unknown handling', () {
    late MlpEngine engine;
    late List<double> sample;

    setUp(() {
      engine = MlpEngine(
        parseManifestString(
          File(repoPath('tests/fixtures/model_parity.json')).readAsStringSync(),
        ),
      );
      final input = loadJsonFile('tests/fixtures/inputs_parity.json')['inputs'] as List;
      sample = [for (final value in input[0] as List) (value as num).toDouble()];
    });

    test('reports an unknown label above a very high threshold', () {
      final result = engine.classify(sample, threshold: 0.99);
      expect(result.unknown, isTrue);
      expect(result.label, 'unknown');
      expect(result.confidence, greaterThan(0.0));
    });

    test('reports a known label below a very low threshold', () {
      final result = engine.classify(sample, threshold: 0.01);
      expect(result.unknown, isFalse);
      expect(result.label, 'class_a');
    });

    test('rejects an invalid threshold', () {
      expect(() => engine.classify(sample, threshold: 1.5),
          throwsA(isA<ArgumentError>()));
      expect(() => engine.classify(sample, threshold: -0.5),
          throwsA(isA<ArgumentError>()));
    });
  });
}
