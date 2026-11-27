import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_learning_store.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_reference_catalog.dart';
import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_sign_stabilizer.dart';

MlpEngine _islTestEngine({
  int inputSize = BimanualFeatureExtractor.featureDim,
  List<String> labels = const ['A', 'B', 'no_sign'],
  List<double> biases = const [6.0, -6.0, -6.0],
}) {
  final weights = List<List<double>>.generate(
    inputSize,
    (_) => List<double>.filled(labels.length, 0.0),
  );
  return MlpEngine(
    parseManifest({
      'format_version': 1,
      'model_version': 'isl-bimanual-test-v1',
      'name': 'isl-bimanual-test',
      'input': {
        'name': 'bimanual_landmarks',
        'size': inputSize,
        'normalization': {
          'mean': List<double>.filled(inputSize, 0.0),
          'std': List<double>.filled(inputSize, 1.0),
        },
      },
      'layers': [
        {
          'type': 'dense',
          'units': labels.length,
          'activation': 'softmax',
          'weights': weights,
          'biases': biases,
        },
      ],
      'output': {
        'activation': 'softmax',
        'labels': labels,
      },
      'metrics': {},
    }),
  );
}

void main() {
  test('TemporalSignStabilizer smooths, deduplicates, resets on no-sign, and clears on reset', () {
    final stabilizer = TemporalSignStabilizer(
      windowSize: 5,
      requiredConsensus: 3,
      noSignResetCount: 3,
    );

    // 2 frames of 'A' are below consensus 3.
    expect(stabilizer.observe(label: 'A', confidence: 0.9).confirmedLabel, isNull);
    expect(stabilizer.observe(label: 'A', confidence: 0.9).confirmedLabel, isNull);

    // 3rd frame confirms 'A' once.
    final third = stabilizer.observe(label: 'A', confidence: 0.9);
    expect(third.confirmedLabel, 'A');
    expect(third.newlyConfirmed, isTrue);
    expect(third.isDuplicate, isFalse);

    // 4th frame of 'A' is suppressed as duplicate.
    final fourth = stabilizer.observe(label: 'A', confidence: 0.9);
    expect(fourth.confirmedLabel, 'A');
    expect(fourth.newlyConfirmed, isFalse);
    expect(fourth.isDuplicate, isTrue);

    // 3 consecutive no-sign frames reset duplicate suppression so 'A' can confirm again.
    stabilizer.observe(label: null);
    stabilizer.observe(label: null);
    final resetFrame = stabilizer.observe(label: null);
    expect(resetFrame.confirmedLabel, isNull);
    expect(stabilizer.lastEmittedLabel, isNull);

    stabilizer.observe(label: 'A', confidence: 0.85);
    stabilizer.observe(label: 'A', confidence: 0.85);
    final reconfirmed = stabilizer.observe(label: 'A', confidence: 0.85);
    expect(reconfirmed.newlyConfirmed, isTrue);

    // Explicit reset cancels stale state.
    stabilizer.reset();
    expect(stabilizer.windowLength, 0);
    expect(stabilizer.lastEmittedLabel, isNull);
  });

  test('IslInferenceService reports unavailable when asset is absent and never substitutes HaGRIDv2', () async {
    final service = IslInferenceService(
      assetLoader: (_) async => null,
    );
    final availability = await service.load();
    expect(availability, IslModelAvailability.unavailable);
    expect(service.isAvailable, isFalse);
    expect(
      service.classify(
        frameFeatures: List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
      ),
      isNull,
    );
  });

  test('IslInferenceService rejects mismatched input size and classifies valid 93-dim vector', () async {
    final badService = IslInferenceService(
      assetLoader: (_) async => '''
{
  "format_version": 1,
  "model_version": "bad",
  "name": "bad",
  "input": {"name": "x", "size": 42, "normalization": {"mean": ${List<double>.filled(42, 0.0)}, "std": ${List<double>.filled(42, 1.0)}}},
  "layers": [{"type": "dense", "units": 2, "activation": "softmax", "weights": ${List.generate(42, (_) => [0.0, 0.0])}, "biases": [1.0, 0.0]}],
  "output": {"activation": "softmax", "labels": ["a", "b"]},
  "metrics": {}
}
''',
    );
    expect(await badService.load(), IslModelAvailability.error);
    expect(badService.errorMessage, contains('42'));

    final goodService = IslInferenceService(engine: _islTestEngine());
    expect(await goodService.load(), IslModelAvailability.available);
    final pred = goodService.classify(
      frameFeatures: List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
    );
    expect(pred, isNotNull);
    expect(pred!.label, 'A');
    expect(pred.unknown, isFalse);
  });

  test('IslReferenceCatalog covers A-Z, 0-9, common vocabulary, lookup, and fingerspelling fallback', () {
    expect(IslReferenceCatalog.alphabet.length, 26);
    expect(IslReferenceCatalog.numbers.length, 10);
    expect(IslReferenceCatalog.vocabulary.length, greaterThanOrEqualTo(12));

    // Dynamic letters J and Z explicitly flagged.
    final j = IslReferenceCatalog.findExact('J');
    final z = IslReferenceCatalog.findExact('Z');
    expect(j?.isDynamic, isTrue);
    expect(z?.isDynamic, isTrue);

    // Dictionary match
    final helpOutcome = IslReferenceCatalog.lookup('Help');
    expect(helpOutcome.kind, LookupKind.dictionaryMatch);
    expect(helpOutcome.matches.first.label, 'Help');

    // Fingerspelling fallback for unlisted word
    final nameOutcome = IslReferenceCatalog.lookup('Ria');
    expect(nameOutcome.kind, LookupKind.fingerspellingFallback);
    expect(nameOutcome.fingerspelling.map((t) => t.character).toList(), ['R', 'I', 'A']);

    // Missing when fallback disabled
    final disabledOutcome = IslReferenceCatalog.lookup(
      'Ria',
      allowFingerspellingFallback: false,
    );
    expect(disabledOutcome.kind, LookupKind.missing);
  });

  test('PreferencesIslLearningStore persists and clears practiced sign IDs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = PreferencesIslLearningStore(prefs);

    expect(await store.loadPracticedIds(), isEmpty);
    await store.savePracticedIds({'alpha_a', 'vocab_help'});
    expect(await store.loadPracticedIds(), {'alpha_a', 'vocab_help'});

    await store.clear();
    expect(await store.loadPracticedIds(), isEmpty);
  });
}
