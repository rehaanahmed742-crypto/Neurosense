import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_landmark_buffer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IslPrototypeService availability and manifest validation', () {
    test('reports unavailable honestly when isl-proto-10k-v1.json is absent', () async {
      final absentService = IslPrototypeService(
        assetLoader: (_) async => null,
      );
      expect(absentService.availability, IslModelAvailability.unknown);
      expect(await absentService.load(), IslModelAvailability.unavailable);
      expect(absentService.isAvailable, isFalse);

      final emptySeq = TemporalLandmarkBuffer().sequence();
      expect(absentService.classify(emptySeq), isNull);

      // Default assetLoader against the real bundle must also report unavailable
      // rather than fabricating weights when the asset is not bundled.
      final defaultService = IslPrototypeService();
      expect(await defaultService.load(), IslModelAvailability.unavailable);
      expect(defaultService.isAvailable, isFalse);
      expect(defaultService.classify(emptySeq), isNull);
    });

    test('reports error on malformed manifest or truncated float16 buffer', () async {
      final badFormatService = IslPrototypeService(
        assetLoader: (_) async => jsonEncode({
          'formatVersion': 99,
          'modelVersion': 'bad',
        }),
      );
      expect(await badFormatService.load(), IslModelAvailability.error);
      expect(badFormatService.isAvailable, isFalse);
      expect(badFormatService.errorMessage, isNotNull);

      final truncatedPayload = IslPrototypeService.buildTestManifestJson(
        inputSize: 4,
        embeddingDim: 2,
        encoderLayers: [
          {
            'units': 2,
            'activation': 'linear',
            'weights': [
              [1.0, 0.0],
              [0.0, 1.0],
              [0.0, 0.0],
              [0.0, 0.0],
            ],
            'biases': [0.0, 0.0],
          },
        ],
        labels: const ['SIGN_A'],
        sourceTags: const ['corpus'],
        prototypes: const [
          [1.0, 0.0],
        ],
      );
      truncatedPayload['prototypesB64'] = base64Encode([0x00, 0x3C]); // Only 1 float16 instead of 2.

      final truncatedService = IslPrototypeService(
        assetLoader: (_) async => jsonEncode(truncatedPayload),
      );
      expect(await truncatedService.load(), IslModelAvailability.error);
      expect(truncatedService.errorMessage, contains('bytes'));
    });
  });

  group('IEEE-754 float16 codec', () {
    test('roundtrips zero, signed zero, normals, subnormals, inf, NaN, and fractions', () {
      // Exact bit patterns
      expect(decodeFloat16(0x0000), 0.0);
      expect(decodeFloat16(0x0000).isNegative, isFalse);
      expect(decodeFloat16(0x8000), 0.0);
      expect(decodeFloat16(0x8000).isNegative, isTrue);

      expect(decodeFloat16(0x3C00), 1.0);
      expect(decodeFloat16(0xBC00), -1.0);
      expect(decodeFloat16(0x4000), 2.0);
      expect(decodeFloat16(0x3800), 0.5);
      expect(decodeFloat16(0x7BFF), 65504.0);
      expect(decodeFloat16(0xFBFF), -65504.0);

      // Subnormals: 0x0001 = 2^-24, 0x03FF = 1023 * 2^-24
      final minSubnormal = math.pow(2.0, -24).toDouble();
      final maxSubnormal = 1023.0 * minSubnormal;
      expect(decodeFloat16(0x0001), closeTo(minSubnormal, 1e-15));
      expect(decodeFloat16(0x8001), closeTo(-minSubnormal, 1e-15));
      expect(decodeFloat16(0x03FF), closeTo(maxSubnormal, 1e-12));

      // Infinities and NaN
      expect(decodeFloat16(0x7C00), double.infinity);
      expect(decodeFloat16(0xFC00), double.negativeInfinity);
      expect(decodeFloat16(0x7E00).isNaN, isTrue);
      expect(decodeFloat16(0xFE01).isNaN, isTrue);

      // Roundtrip encodeFloat16 -> decodeFloat16
      final samples = <double>[
        0.0,
        -0.0,
        1.0,
        -1.0,
        0.5,
        -0.75,
        0.1,
        -0.333333,
        3.14159265,
        -123.45,
        65504.0,
        minSubnormal,
        -minSubnormal,
        maxSubnormal,
        minSubnormal * 17,
      ];
      for (final value in samples) {
        final bits = encodeFloat16(value);
        final decoded = decodeFloat16(bits);
        expect(decoded.isNegative, value.isNegative);
        if (value == 0.0) {
          expect(decoded, 0.0);
        } else {
          final relTol = value.abs() < 1e-4 ? 1e-7 : value.abs() * 1e-3;
          expect(decoded, closeTo(value, relTol));
        }
      }

      // Overflow / underflow / special float64 -> float16
      expect(decodeFloat16(encodeFloat16(70000.0)), double.infinity);
      expect(decodeFloat16(encodeFloat16(-70000.0)), double.negativeInfinity);
      expect(decodeFloat16(encodeFloat16(double.nan)).isNaN, isTrue);
      expect(decodeFloat16(encodeFloat16(1e-12)), 0.0);
    });
  });

  group('Encoder standardization, ReLU, Linear, and L2-normalization', () {
    test('matches exact manual forward pass and L2 normalization', () {
      // Input (3) -> Hidden ReLU (2) -> Linear (2) -> L2 normalize.
      final manifest = IslPrototypeService.buildTestManifest(
        inputSize: 3,
        embeddingDim: 2,
        mean: const [1.0, 2.0, -1.0],
        std: const [2.0, 4.0, 0.5],
        encoderLayers: const [
          {
            'units': 2,
            'activation': 'relu',
            'weights': [
              [1.0, -2.0],
              [0.5, 1.0],
              [-1.0, 0.5],
            ],
            'biases': [0.25, -0.5],
          },
          {
            'units': 2,
            'activation': 'linear',
            'weights': [
              [2.0, -1.0],
              [1.5, 3.0],
            ],
            'biases': [0.5, -0.25],
          },
        ],
        labels: const ['HELLO'],
        sourceTags: const ['corpus'],
        prototypes: const [
          [1.0, 0.0],
        ],
      );

      final service = IslPrototypeService(manifest: manifest);
      // Raw input: [5.0, 0.0, -0.5]
      // Standardized: [(5-1)/2, (0-2)/4, (-0.5 - (-1))/0.5] = [2.0, -0.5, 1.0]
      // Layer 1 pre-act:
      //   z0 = 0.25 + 2.0*1.0 + (-0.5)*0.5 + 1.0*(-1.0) = 0.25 + 2.0 - 0.25 - 1.0 = 1.0 -> relu = 1.0
      //   z1 = -0.5 + 2.0*(-2.0) + (-0.5)*1.0 + 1.0*0.5 = -0.5 - 4.0 - 0.5 + 0.5 = -4.5 -> relu = 0.0
      // Layer 2 (linear):
      //   o0 = 0.5 + 1.0*2.0 + 0.0*1.5 = 2.5
      //   o1 = -0.25 + 1.0*(-1.0) + 0.0*3.0 = -1.25
      // L2 norm = sqrt(2.5^2 + (-1.25)^2) = sqrt(6.25 + 1.5625) = sqrt(7.8125)
      final norm = math.sqrt(7.8125);
      final expected0 = 2.5 / norm;
      final expected1 = -1.25 / norm;

      final embedding = service.encode(const [5.0, 0.0, -0.5]);
      expect(embedding.length, 2);
      expect(embedding[0], closeTo(expected0, 1e-12));
      expect(embedding[1], closeTo(expected1, 1e-12));
      expect(embedding[0] * embedding[0] + embedding[1] * embedding[1], closeTo(1.0, 1e-12));

      expect(
        () => service.encode(const [1.0, 2.0]),
        throwsA(isA<ManifestFormatException>()),
      );
      expect(
        () => service.encode(const [1.0, double.nan, 0.0]),
        throwsA(isA<ManifestFormatException>()),
      );
    });
  });

  group('10,000-prototype Top-K cosine retrieval benchmark', () {
    test('retrieves Top-1/Top-3 accurately, rejects sub-threshold unknown, and queries under 100 ms', () async {
      const inputSize = 2790;
      const hiddenUnits = 256;
      const embeddingDim = 64;
      const prototypeCount = 10000;

      // Deterministic sparse encoder (2790 -> 256 relu -> 64 linear) so that
      // known input vectors map predictably to clean unit embeddings.
      final w1 = List<List<double>>.generate(
        inputSize,
        (i) => List<double>.generate(
          hiddenUnits,
          (j) => i < embeddingDim && j == i ? 1.0 : 0.0,
        ),
      );
      final b1 = List<double>.filled(hiddenUnits, 0.0);

      final w2 = List<List<double>>.generate(
        hiddenUnits,
        (i) => List<double>.generate(
          embeddingDim,
          (j) => i < embeddingDim && j == i ? 1.0 : 0.0,
        ),
      );
      final b2 = List<double>.filled(embeddingDim, 0.0);

      final rng = math.Random(42);
      final labels = <String>[];
      final sourceTags = <String>[];
      final prototypes = <List<double>>[];

      for (var p = 0; p < prototypeCount; p++) {
        labels.add('SIGN_$p');
        sourceTags.add(p % 5 == 0 ? 'islrtc_one_shot_dictionary' : 'include50_train');

        // Keep background prototypes in dimensions 4..63 so planted targets in
        // dimensions 0..3 have deterministic similarities.
        final vec = List<double>.filled(embeddingDim, 0.0);
        var normSq = 0.0;
        for (var d = 4; d < embeddingDim; d++) {
          final v = rng.nextDouble() * 2.0 - 1.0;
          vec[d] = v;
          normSq += v * v;
        }
        final invNorm = 1.0 / math.sqrt(normSq);
        for (var d = 4; d < embeddingDim; d++) {
          vec[d] *= invNorm;
        }
        prototypes.add(vec);
      }

      // Plant Top-3 prototypes at arbitrary indices across the 10,000 bank:
      // Query will encode to unit vector e0 = [1, 0, 0, 0, ...].
      // Top-1 (index 7345): [1.0, 0, 0, ...] -> cosine ~ 1.0
      // Top-2 (index 1204): [0.90, sqrt(1-0.81), 0, ...] -> cosine ~ 0.90
      // Top-3 (index 9876): [0.80, 0, 0.60, 0, ...] -> cosine ~ 0.80
      List<double> unitWithE0(double c0, int otherDim) {
        final v = List<double>.filled(embeddingDim, 0.0);
        v[0] = c0;
        v[otherDim] = math.sqrt(1.0 - c0 * c0);
        return v;
      }

      const top1Idx = 7345;
      const top2Idx = 1204;
      const top3Idx = 9876;

      prototypes[top1Idx] = unitWithE0(1.0, 1);
      labels[top1Idx] = 'NAMASTE';
      sourceTags[top1Idx] = 'islrtc_one_shot_dictionary';

      prototypes[top2Idx] = unitWithE0(0.90, 1);
      labels[top2Idx] = 'THANK_YOU';
      sourceTags[top2Idx] = 'include50_train';

      prototypes[top3Idx] = unitWithE0(0.80, 2);
      labels[top3Idx] = 'WELCOME';
      sourceTags[top3Idx] = 'isl_dictionary_v1';

      final manifestJson = IslPrototypeService.buildTestManifestJson(
        modelVersion: 'isl-proto-10k-v1-test',
        inputSize: inputSize,
        embeddingDim: embeddingDim,
        encoderLayers: [
          {
            'units': hiddenUnits,
            'activation': 'relu',
            'weights': w1,
            'biases': b1,
          },
          {
            'units': embeddingDim,
            'activation': 'linear',
            'weights': w2,
            'biases': b2,
          },
        ],
        labels: labels,
        sourceTags: sourceTags,
        prototypes: prototypes,
      );

      final service = IslPrototypeService(
        assetLoader: (_) async => jsonEncode(manifestJson),
      );
      expect(await service.load(), IslModelAvailability.available);
      expect(service.prototypeCount, prototypeCount);
      expect(service.embeddingDim, embeddingDim);

      // Build a TemporalSequenceResult (30 x 93 = 2790) whose feature[0] = 2.5
      // -> relu(2.5) -> linear(2.5) -> L2-normalized [1.0, 0, 0, ...].
      final buffer = TemporalLandmarkBuffer();
      final frame0 = List<double>.filled(93, 0.0)..[0] = 2.5;
      buffer.push(features: frame0, timestampMs: 100, hasHands: true);
      for (var t = 1; t < 30; t++) {
        buffer.push(
          features: List<double>.filled(93, 0.0),
          timestampMs: 100 + t * 33,
          hasHands: true,
        );
      }
      final sequence = buffer.sequence();
      expect(sequence.flatten().length, inputSize);

      // Warm-up call + timed benchmark call.
      final warmup = service.classify(sequence, topK: 3, threshold: 0.55);
      expect(warmup, isNotNull);

      final prediction = service.classify(sequence, topK: 3, threshold: 0.55)!;
      expect(prediction.prototypeCount, prototypeCount);
      expect(prediction.unknown, isFalse);
      expect(prediction.label, 'NAMASTE');
      expect(prediction.matches.length, 3);

      expect(prediction.matches[0].label, 'NAMASTE');
      expect(prediction.matches[0].similarity, closeTo(1.0, 1e-3));
      expect(prediction.matches[0].isOneShotDictionaryEntry, isTrue);

      expect(prediction.matches[1].label, 'THANK_YOU');
      expect(prediction.matches[1].similarity, closeTo(0.90, 2e-3));
      expect(prediction.matches[1].isOneShotDictionaryEntry, isFalse);

      expect(prediction.matches[2].label, 'WELCOME');
      expect(prediction.matches[2].similarity, closeTo(0.80, 2e-3));
      expect(prediction.matches[2].isOneShotDictionaryEntry, isTrue);

      expect(
        prediction.matches[0].similarity,
        greaterThan(prediction.matches[1].similarity),
      );
      expect(
        prediction.matches[1].similarity,
        greaterThan(prediction.matches[2].similarity),
      );

      // Latency across 10,000 prototypes must be well below 100 ms.
      debugPrint(
        '10,000x64 prototype cosine Top-3 query latency: '
        '${prediction.latencyMs.toStringAsFixed(3)} ms '
        '(warmup=${warmup!.latencyMs.toStringAsFixed(3)} ms)',
      );
      expect(prediction.latencyMs, lessThan(100.0));

      // Sub-threshold query: encode to e3 = [0, 0, 0, 1, 0, ...], which is
      // orthogonal to every prototype in the 10,000-entry bank (similarity 0.0).
      final orthogonalBuffer = TemporalLandmarkBuffer();
      final orthoFrame = List<double>.filled(93, 0.0)..[3] = 1.0;
      orthogonalBuffer.push(features: orthoFrame, timestampMs: 100, hasHands: true);
      for (var t = 1; t < 30; t++) {
        orthogonalBuffer.push(
          features: List<double>.filled(93, 0.0),
          timestampMs: 100 + t * 33,
          hasHands: true,
        );
      }

      final unknownPred = service.classify(
        orthogonalBuffer.sequence(),
        topK: 3,
        threshold: 0.55,
      )!;
      expect(unknownPred.unknown, isTrue);
      expect(unknownPred.label, 'unknown');
      expect(unknownPred.topMatch, isNotNull);
      expect(unknownPred.topMatch!.similarity, closeTo(0.0, 1e-4));
      expect(unknownPred.latencyMs, lessThan(100.0));
    });
  });
}
