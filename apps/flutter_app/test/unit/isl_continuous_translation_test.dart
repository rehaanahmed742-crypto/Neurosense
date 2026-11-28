import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/gesturemind/data/continuous_translation_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/recorded_video_translation_service.dart';
import 'package:neurosense_x/features/gesturemind/domain/continuous_sign_segmenter.dart';
import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/multimodal_sign_features.dart';

class _FakeBackend implements ContinuousTranslationBackend {
  _FakeBackend(this.englishOut, {this.tokens = const ['HELLO']});

  final String englishOut;
  final double confidence = 0.92;
  final List<String> tokens;

  @override
  String get modelVersion => 'test-continuous-v1';

  @override
  List<String> get supportedDomains => const ['general'];

  @override
  ContinuousTranslationResult? translateSequence({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) {
    return ContinuousTranslationResult(
      englishText: englishOut,
      signTokens: tokens,
      confidence: confidence,
      isUncertain: false,
      isPartial: isPartial,
      modelVersion: modelVersion,
    );
  }
}

class _FakeVideoSource implements LocalVideoLandmarkSource {
  @override
  Future<List<({int timestampMs, List<List<double>> windowFrames})>> extractWindows(
    String videoPath, {
    required bool Function() isCancelled,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.5);
    return [
      (
        timestampMs: 1000,
        windowFrames: [List<double>.filled(MultimodalSignFeatureExtractor.featureDim, 0.1)],
      ),
      (
        timestampMs: 3200,
        windowFrames: [List<double>.filled(MultimodalSignFeatureExtractor.featureDim, 0.2)],
      ),
    ];
  }
}

File _locateRepoFile(String relativeFromRepoRoot) {
  for (final prefix in const ['../../', '']) {
    final f = File('$prefix$relativeFromRepoRoot');
    if (f.existsSync()) return f;
  }
  throw StateError('Could not locate $relativeFromRepoRoot');
}

File _locateParityFixture() => _locateRepoFile('tests/fixtures/isl_multimodal_parity.json');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('MultimodalSignFeatureExtractor 115-dim parity matches Python goldens', () {
    final fixture = jsonDecode(_locateParityFixture().readAsStringSync()) as Map<String, dynamic>;
    final cases = (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>();
    const extractor = MultimodalSignFeatureExtractor();

    expect(cases, isNotEmpty);
    for (final c in cases) {
      final rot = c['rotation_degrees'] as int;
      final handsRaw = (c['hands'] as List<dynamic>).cast<Map<String, dynamic>>();
      final hands = handsRaw.map((h) {
        final pts = (h['points'] as List<dynamic>)
            .map((p) => p as List<dynamic>)
            .map((p) => Offset(
                  (p[0] as num).toDouble(),
                  (p[1] as num).toDouble(),
                ))
            .toList(growable: false);
        return HandObservation(
          handedness: HandObservation.parseHandedness(h['handedness'] as String?),
          points: pts,
        );
      }).toList(growable: false);

      UpperBodyPoseObservation? pose;
      if (c['pose_points'] != null) {
        final posePts = (c['pose_points'] as List<dynamic>)
            .map((p) => p as List<dynamic>)
            .map((p) => Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()))
            .toList(growable: false);
        final poseVis = (c['pose_visibility'] as List<dynamic>?)
            ?.map((v) => (v as num).toDouble())
            .toList(growable: false);
        pose = UpperBodyPoseObservation(points: posePts, visibility: poseVis);
      }

      final prev = (c['prev_bimanual'] as List<dynamic>?)
          ?.map((v) => (v as num).toDouble())
          .toList(growable: false);
      final expected = (c['expected_features'] as List<dynamic>)
          .map((v) => (v as num).toDouble())
          .toList(growable: false);

      final result = extractor.extract(
        hands,
        pose: pose,
        rotationDegrees: rot,
        previousBimanualFeatures: prev,
      );
      expect(result, isNotNull, reason: 'Failed on case ${c['name']}');
      expect(result!.features.length, 115);
      for (var i = 0; i < 115; i++) {
        expect(
          result.features[i],
          closeTo(expected[i], 1e-6),
          reason: 'Mismatch in case ${c['name']} at index $i',
        );
      }
    }
  });

  test('ContinuousSignSegmenter handles pauses, transitions, intentional repeats, and reset', () {
    final seg = ContinuousSignSegmenter(
      pauseBoundaryMs: 500,
      repeatCooldownMs: 300,
      minActiveFramesForAutoFinalize: 2,
    );

    final s1 = seg.observeFrame(timestampMs: 100, hasHands: true, motionEnergy: 0.05, token: 'HELLO');
    expect(s1.phase, ContinuousSigningPhase.partialRecognition);
    expect(s1.activeTokens, ['HELLO']);

    // Immediate duplicate without transition blank is collapsed.
    final s2 = seg.observeFrame(timestampMs: 200, hasHands: true, motionEnergy: 0.05, token: 'HELLO');
    expect(s2.activeTokens, ['HELLO']);

    // Blank transition + cooldown allows intentional repeat of HELLO.
    seg.observeFrame(timestampMs: 350, hasHands: true, motionEnergy: 0.05, token: null);
    final s3 = seg.observeFrame(timestampMs: 700, hasHands: true, motionEnergy: 0.05, token: 'HELLO');
    expect(s3.activeTokens, ['HELLO', 'HELLO']);

    // Silence past pauseBoundaryMs finalizes utterance.
    final s4 = seg.observeFrame(timestampMs: 1300, hasHands: false, motionEnergy: 0.0);
    expect(s4.didFinalize, isTrue);
    expect(s4.finalizedTokens, ['HELLO', 'HELLO']);
    expect(s4.phase, ContinuousSigningPhase.finalizedUtterance);

    // Manual finish & reset behavior.
    seg.observeFrame(timestampMs: 1500, hasHands: true, motionEnergy: 0.04, token: 'HELP');
    final manual = seg.finishUtterance(timestampMs: 1600);
    expect(manual.didFinalize, isTrue);
    expect(manual.finalizedTokens, ['HELP']);

    seg.observeFrame(timestampMs: 1700, hasHands: true, motionEnergy: 0.04, token: 'WATER');
    seg.reset();
    expect(seg.phase, ContinuousSigningPhase.idle);
    expect(seg.activeTokens, isEmpty);
  });

  test('TranslationSanityGuard enforces confidence, negation, and number preservation', () {
    final lowConf = TranslationSanityGuard.validate(
      rawEnglish: 'Hello there',
      sourceTokens: const ['HELLO'],
      confidence: 0.3,
      threshold: 0.6,
      isPartial: false,
      modelVersion: 'test-v1',
    );
    expect(lowConf.isUncertain, isTrue);
    expect(lowConf.englishText, TranslationSanityGuard.uncertainFallbackMessage);

    final negDrop = TranslationSanityGuard.validate(
      rawEnglish: 'I need water.',
      sourceTokens: const ['NO', 'WATER'],
      confidence: 0.9,
      threshold: 0.6,
      isPartial: false,
      modelVersion: 'test-v1',
    );
    expect(negDrop.isUncertain, isTrue);
    expect(negDrop.uncertaintyReason, 'negation_mismatch');

    final numDrop = TranslationSanityGuard.validate(
      rawEnglish: 'Take tablet now.',
      sourceTokens: const ['2', 'TABLET'],
      confidence: 0.9,
      threshold: 0.6,
      isPartial: false,
      modelVersion: 'test-v1',
    );
    expect(numDrop.isUncertain, isTrue);
    expect(numDrop.uncertaintyReason, 'number_mismatch');

    final valid = TranslationSanityGuard.validate(
      rawEnglish: 'No water now, take 2 tablets.',
      sourceTokens: const ['NO', '2', 'TABLET'],
      confidence: 0.92,
      threshold: 0.6,
      isPartial: false,
      modelVersion: 'test-v1',
    );
    expect(valid.isUncertain, isFalse);
    expect(valid.englishText, 'No water now, take 2 tablets.');
  });

  test('ContinuousIslTranslationService honestly reports unavailable when no model is bundled', () async {
    final service = ContinuousIslTranslationService(assetLoader: (_) async => null);
    final availability = await service.load();
    expect(availability, IslModelAvailability.unavailable);
    expect(service.isAvailable, isFalse);
    expect(
      service.translate(
        sequenceFrames: [List<double>.filled(115, 0.0)],
        observedTokens: const ['HELLO'],
        isPartial: false,
      ),
      isNull,
    );
  });

  test('RecordedVideoTranslationService exports SRT/VTT/TXT and discloses unavailable continuous model', () async {
    final tmpDir = await Directory.systemTemp.createTemp('nsx_video_test_');
    addTearDown(() async => tmpDir.delete(recursive: true));
    final videoFile = File('${tmpDir.path}/sample.mp4')..writeAsBytesSync([0, 1, 2]);

    final unavailSvc = RecordedVideoTranslationService(
      translationService: ContinuousIslTranslationService(assetLoader: (_) async => null),
    );
    final unavailRes = await unavailSvc.processVideo(videoFile.path);
    expect(unavailRes.modelAvailable, isFalse);
    expect(unavailRes.segments, isEmpty);
    expect(unavailRes.statusMessage, contains('not bundled'));

    final mockSvc = RecordedVideoTranslationService(
      translationService: ContinuousIslTranslationService(
        backend: _FakeBackend('Please call the doctor.', tokens: const ['CALL', 'DOCTOR']),
      ),
      videoSource: _FakeVideoSource(),
    );
    final okRes = await mockSvc.processVideo(videoFile.path);
    expect(okRes.modelAvailable, isTrue);
    expect(okRes.segments.length, 2);
    expect(okRes.toSrt(), contains('00:00:01,000 --> 00:00:03,200'));
    expect(okRes.toVtt(), startsWith('WEBVTT'));
    expect(okRes.toVtt(), contains('00:00:01.000 --> 00:00:03.200'));
    expect(okRes.toPlainText(), 'Please call the doctor.\nPlease call the doctor.');
  });

  test('ContinuousSignSegmenter supports neural sequenceMode pause & manual finalization and spurious jitter reset', () {
    final seg = ContinuousSignSegmenter(
      pauseBoundaryMs: 500,
      minActiveFramesForAutoFinalize: 4,
    );

    // Spurious 2-frame jitter without reaching minActiveFramesForAutoFinalize resets on pause.
    seg.observeFrame(timestampMs: 100, hasHands: true, motionEnergy: 0.05, sequenceMode: true);
    seg.observeFrame(timestampMs: 160, hasHands: true, motionEnergy: 0.05, sequenceMode: true);
    final jitterEnd = seg.observeFrame(timestampMs: 800, hasHands: false, motionEnergy: 0.0, sequenceMode: true);
    expect(jitterEnd.didFinalize, isFalse);
    expect(jitterEnd.phase, ContinuousSigningPhase.idle);

    // Sustained signing >= 4 active frames enters partialRecognition and auto-finalizes on pause!
    for (var i = 0; i < 4; i++) {
      final snap = seg.observeFrame(
        timestampMs: 1000 + i * 60,
        hasHands: true,
        motionEnergy: 0.05,
        sequenceMode: true,
      );
      if (i == 3) {
        expect(snap.phase, ContinuousSigningPhase.partialRecognition);
      }
    }
    final boundarySnap = seg.observeFrame(
      timestampMs: 1500,
      hasHands: false,
      motionEnergy: 0.0,
      sequenceMode: true,
    );
    expect(boundarySnap.phase, ContinuousSigningPhase.utteranceBoundary);
    expect(boundarySnap.didFinalize, isFalse);

    final finalSnap = seg.observeFrame(
      timestampMs: 1750,
      hasHands: false,
      motionEnergy: 0.0,
      sequenceMode: true,
    );
    expect(finalSnap.didFinalize, isTrue);
    expect(finalSnap.phase, ContinuousSigningPhase.finalizedUtterance);

    // Manual finishUtterance also finalizes active sequence when sequenceMode is active.
    seg.observeFrame(timestampMs: 2000, hasHands: true, motionEnergy: 0.05, sequenceMode: true);
    final manual = seg.finishUtterance(timestampMs: 2100, requireTokens: false);
    expect(manual.didFinalize, isTrue);
    expect(manual.phase, ContinuousSigningPhase.finalizedUtterance);
  });

  test('TranslationSanityGuard never un-flags uncertain fallback messages', () {
    final guarded = TranslationSanityGuard.validate(
      rawEnglish: TranslationSanityGuard.uncertainFallbackMessage,
      sourceTokens: const ['hello'],
      confidence: 0.95,
      threshold: 0.6,
      isPartial: false,
      modelVersion: 'test-v1',
    );
    expect(guarded.isUncertain, isTrue);
    expect(guarded.englishText, TranslationSanityGuard.uncertainFallbackMessage);
  });

  test('Bundled ContinuousNeuralTranslatorBackend matches Python parity fixture across holistic, hands-only, and >64 resample cases', () {
    final manifestFile = _locateRepoFile(
      'apps/flutter_app/assets/models/isl-continuous-translator-v6.json',
    );
    final fixtureFile = _locateRepoFile(
      'tests/fixtures/isl_continuous_model_v6_parity.json',
    );
    final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
    final backend = ContinuousNeuralTranslatorBackend.fromManifest(manifest);
    final fixture = jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
    final cases = (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(cases, isNotEmpty);

    final sw = Stopwatch()..start();
    for (final c in cases) {
      final frames = (c['frames'] as List<dynamic>)
          .map(
            (row) => (row as List<dynamic>)
                .map((v) => (v as num).toDouble())
                .toList(growable: false),
          )
          .toList(growable: false);
      final expected = c['expected'] as Map<String, dynamic>;
      final actual = backend.forwardDetailedForTest(frames);

      expect(actual.english, expected['english'], reason: 'English mismatch on ${c['name']}');
      expect(actual.decodedTokens, (expected['decoded_tokens'] as List<dynamic>).cast<String>(),
          reason: 'Decoded tokens mismatch on ${c['name']}');
      expect(actual.ctcTokens, (expected['ctc_tokens'] as List<dynamic>).cast<String>(),
          reason: 'CTC tokens mismatch on ${c['name']}');
      expect(actual.seqConfidence, closeTo((expected['seq_confidence'] as num).toDouble(), 5e-4),
          reason: 'Seq confidence mismatch on ${c['name']}');
      expect(actual.ctcConfidence, closeTo((expected['ctc_confidence'] as num).toDouble(), 5e-4),
          reason: 'CTC confidence mismatch on ${c['name']}');

      final expEnc = (expected['enc_mean_head'] as List<dynamic>).cast<num>();
      for (var i = 0; i < expEnc.length; i++) {
        expect(actual.encMeanHead[i], closeTo(expEnc[i].toDouble(), 2e-4),
            reason: 'enc_mean_head[$i] mismatch on ${c['name']}');
      }
      final expLogits = (expected['first_step_logits_head'] as List<dynamic>).cast<num>();
      for (var i = 0; i < expLogits.length; i++) {
        expect(actual.firstStepLogitsHead[i], closeTo(expLogits[i].toDouble(), 1e-3),
            reason: 'first_step_logits_head[$i] mismatch on ${c['name']}');
      }
    }
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });

  test('P0: no-sign frames are rejected instead of producing a canned sentence', () async {
    final manifestJson = _locateRepoFile(
      'apps/flutter_app/assets/models/isl-continuous-translator-v6.json',
    ).readAsStringSync();
    final service = ContinuousIslTranslationService(
      assetLoader: (_) async => manifestJson,
    );
    expect(await service.load(), IslModelAvailability.available);

    // No hand evidence at feature indices 84/85: byte-for-byte empty input.
    final noSign = List<List<double>>.generate(
      64,
      (_) => List<double>.filled(115, 0.0),
      growable: false,
    );
    // Fully empty input is trimmed to zero frames: no translation at all.
    expect(
      service.translate(
        sequenceFrames: noSign,
        observedTokens: const [],
        isPartial: false,
        threshold: 0.6,
      ),
      isNull,
    );

    // Frames with data but no hand evidence reach the explicit no-sign guard.
    final noHands = List<List<double>>.generate(
      64,
      (_) {
        final f = List<double>.filled(115, 0.0);
        f[10] = 0.1; // non-zero so edge trimming keeps the frame
        return f;
      },
      growable: false,
    );
    final result = service.translate(
      sequenceFrames: noHands,
      observedTokens: const [],
      isPartial: false,
      threshold: 0.6,
    );
    expect(result, isNotNull);
    expect(result!.isUncertain, isTrue);
    expect(result.uncertaintyReason, 'no_sign_detected');
    expect(result.englishText, TranslationSanityGuard.waitingForSigningMessage);
    expect(result.englishText, isNot('Congratulations.'));
    service.disposeWorker();
  });

  test('P0: trained OOD head accepts in-domain signing and rejects unsupported signing', () async {
    final manifestJson = _locateRepoFile(
      'apps/flutter_app/assets/models/isl-continuous-translator-v6.json',
    ).readAsStringSync();
    final oodJson = _locateRepoFile(
      'apps/flutter_app/assets/models/isl-continuous-translator-v6-ood.json',
    ).readAsStringSync();
    final fixture = jsonDecode(
      _locateRepoFile('tests/fixtures/isl_continuous_model_v6_parity.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final firstCase = (fixture['cases'] as List<dynamic>).first as Map<String, dynamic>;
    final inDomain = (firstCase['frames'] as List<dynamic>)
        .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
        .toList();

    final service = ContinuousIslTranslationService(
      assetLoader: (path) async => path == ContinuousIslTranslationService.oodAssetPath
          ? oodJson
          : manifestJson,
    );
    expect(await service.load(), IslModelAvailability.available);

    final accepted = service.translate(
      sequenceFrames: inDomain,
      observedTokens: const [],
      isPartial: false,
      threshold: 0.6,
    );
    expect(accepted, isNotNull);
    expect(accepted!.isUncertain, isFalse);

    // Deterministic OOD: visible hand-presence flag but meaningless landmarks.
    final oodFrames = List<List<double>>.generate(64, (t) {
      final f = List<double>.filled(115, 0.0);
      for (var j = 0; j < 115; j++) {
        f[j] = (((t * 37 + j * 17) % 23) / 100.0) - 0.1;
      }
      f[84] = 1.0;
      return f;
    });
    final rejected = service.translate(
      sequenceFrames: oodFrames,
      observedTokens: const [],
      isPartial: false,
      threshold: 0.6,
    );
    expect(rejected, isNotNull);
    expect(rejected!.isUncertain, isTrue);
    expect(
      rejected.uncertaintyReason,
      anyOf('out_of_distribution', 'below_confidence_threshold'),
    );
    expect(rejected.englishText, TranslationSanityGuard.unsupportedSigningMessage);
    service.disposeWorker();
  });

  test('ContinuousIslTranslationService.translateAsync executes off-UI worker isolate cleanly', () async {
    final manifestJson = _locateRepoFile(
      'apps/flutter_app/assets/models/isl-continuous-translator-v6.json',
    ).readAsStringSync();
    final fixture = jsonDecode(
      _locateRepoFile('tests/fixtures/isl_continuous_model_v6_parity.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final firstCase = (fixture['cases'] as List<dynamic>).first as Map<String, dynamic>;
    final frames = (firstCase['frames'] as List<dynamic>)
        .map(
          (row) => (row as List<dynamic>)
              .map((v) => (v as num).toDouble())
              .toList(growable: false),
        )
        .toList(growable: false);
    final expected = firstCase['expected'] as Map<String, dynamic>;

    final service = ContinuousIslTranslationService(
      assetLoader: (_) async => manifestJson,
    );
    final avail = await service.load();
    expect(avail, IslModelAvailability.available);
    expect(service.usesNeuralBackend, isTrue);

    final res = await service.translateAsync(
      sequenceFrames: frames,
      observedTokens: const [],
      isPartial: false,
      threshold: 0.5,
    );
    expect(res, isNotNull);
    expect(res!.englishText, expected['english']);
    expect(res.signTokens, (expected['ctc_tokens'] as List<dynamic>).cast<String>());

    service.disposeWorker();
  });
}
