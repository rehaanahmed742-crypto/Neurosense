import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';

/// Prints the maximum absolute difference between the Dart engine and the
/// Python-generated expected predictions for the shared fixture.
void main() {
  final repoRoot = Directory('../..').absolute.path; // repository root
  final model = parseManifestString(
    File('$repoRoot/tests/fixtures/model_parity.json').readAsStringSync(),
  );
  final inputs = [
    for (final row in jsonDecode(
            File('$repoRoot/tests/fixtures/inputs_parity.json').readAsStringSync())['inputs']
        as List)
      [for (final value in row as List) (value as num).toDouble()],
  ];
  final expected = [
    for (final row in jsonDecode(
            File('$repoRoot/tests/fixtures/expected_parity.json').readAsStringSync())['predictions']
        as List)
      [for (final value in row as List) (value as num).toDouble()],
  ];
  final engine = MlpEngine(model);
  var maxDiff = 0.0;
  for (var i = 0; i < expected.length; i++) {
    final actual = engine.predict(inputs[i]);
    for (var j = 0; j < expected[i].length; j++) {
      maxDiff = math.max(maxDiff, (actual[j] - expected[i][j]).abs());
    }
  }
  stdout.writeln('dart_vs_expected_max_abs_diff=${maxDiff.toStringAsExponential(3)}');
}
