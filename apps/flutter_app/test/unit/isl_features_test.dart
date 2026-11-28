import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/gesturemind/data/asl_reference_catalog.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_learning_store.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_reference_catalog.dart';
import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_landmark_buffer.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_sign_stabilizer.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_controller.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_message.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';

class _FakeSpeechRecognizer implements SpeechRecognizer {
  final StreamController<SpeechEvent> _results = StreamController<SpeechEvent>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();
  final StreamController<String> _statuses = StreamController<String>.broadcast();

  bool started = false;
  bool stopped = false;

  @override
  Future<bool> initialize() async => true;

  @override
  bool get isAvailable => true;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Stream<SpeechEvent> get results => _results.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Stream<String> get statuses => _statuses.stream;

  @override
  Future<void> start() async {
    started = true;
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  void emitResult(String text, {bool finalResult = false}) {
    _results.add(SpeechEvent(text: text, finalResult: finalResult));
  }

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }
}

class _FakeCam implements GestureCameraSession {
  _FakeCam(this._desc);
  final CameraDescription _desc;

  @override
  CameraController? get controller => null;

  @override
  CameraDescription get description => _desc;

  @override
  DeviceOrientation get deviceOrientation => DeviceOrientation.portraitUp;

  @override
  bool get isStreamingImages => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) async {}

  @override
  Future<void> stopImageStream() async {}

  @override
  Future<void> dispose() async {}
}

class _FakeLandmarker implements HandLandmarkerSession {
  @override
  Stream<HandLandmarkerResult> get results => const Stream.empty();

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {}

  @override
  Future<void> dispose() async {}
}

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
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('GestureMindController switches cleanly between static and temporal ISL task modes', () async {
    const temporalDim =
        TemporalLandmarkBuffer.defaultMaxFrames * BimanualFeatureExtractor.featureDim;
    final staticService = IslInferenceService(engine: _islTestEngine());
    final temporalService = IslInferenceService(
      engine: _islTestEngine(
        inputSize: temporalDim,
        labels: const ['hello', 'thankyou'],
        biases: const [5.0, -5.0],
      ),
      assetPath: IslInferenceService.defaultTemporalAssetPath,
    );
    final controller = GestureMindController(
      islService: staticService,
      islTemporalService: temporalService,
      initialMode: GestureRecognitionMode.isl,
    );

    expect(controller.islTaskMode, IslTaskMode.alphabetDigits);
    expect(controller.islModelAvailable, isTrue);

    await controller.setIslTaskMode(IslTaskMode.isolatedWords);
    expect(controller.islTaskMode, IslTaskMode.isolatedWords);
    expect(controller.islModelAvailable, isTrue);

    final pred = temporalService.classify(
      frameFeatures: List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
      sequence: TemporalSequenceResult(
        frames: List.generate(
          TemporalLandmarkBuffer.defaultMaxFrames,
          (_) => List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
        ),
        mask: List<double>.filled(TemporalLandmarkBuffer.defaultMaxFrames, 1.0),
      ),
    );
    expect(pred, isNotNull);
    expect(pred!.label, 'hello');
    controller.dispose();
  });

  test('IslInferenceService loads real bundled isl-bimanual-mlp-v1 asset cleanly', () async {
    final service = IslInferenceService();
    final availability = await service.load();
    expect(availability, IslModelAvailability.available);
    expect(service.modelVersion, 'isl-bimanual-mlp-v1');
    expect(service.labels.length, 36);
    final pred = service.classify(
      frameFeatures: List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
      threshold: 0.01,
    );
    expect(pred, isNotNull);
    expect(pred!.unknown, isFalse);
  });

  test('AslReferenceCatalog covers 26 1-hand A-Z, 10 0-9, 30+ signs, lookup, and fingerspelling', () {
    expect(AslReferenceCatalog.alphabet.length, 26);
    expect(
      AslReferenceCatalog.alphabet.every((e) => e.handedness == IslHandedness.oneHand),
      isTrue,
    );
    expect(AslReferenceCatalog.numbers.length, 10);
    expect(
      AslReferenceCatalog.numbers.every((e) => e.handedness == IslHandedness.oneHand),
      isTrue,
    );
    expect(AslReferenceCatalog.vocabulary.length, greaterThanOrEqualTo(36));
    expect(
      AslReferenceCatalog.grammarUnavailableLabel,
      'Full ASL Grammar Translation: Not available',
    );

    final j = AslReferenceCatalog.findExact('J');
    final z = AslReferenceCatalog.findExact('Z');
    final a = AslReferenceCatalog.findExact('A');
    expect(j?.isDynamic, isTrue);
    expect(z?.isDynamic, isTrue);
    expect(a?.isDynamic, isFalse);

    for (final word in const [
      'Hello',
      'Thank You',
      'Please',
      'Sorry',
      'Yes',
      'No',
      'Help',
      'Water',
      'Eat',
      'Drink',
      'Pain',
      'Doctor',
      'Hospital',
      'Bathroom',
      'Stop',
      'Wait',
      'More',
      'Home',
      'Family',
      'Love',
      'Tired',
      'Sick',
      'Call',
      'Name',
      'Who',
      'What',
      'Where',
      'When',
      'Good',
      'Bad',
      'Friend',
      'Want',
      'Need',
      'Understand',
      'Finish',
      'Hungry',
    ]) {
      final outcome = AslReferenceCatalog.lookup(word);
      expect(outcome.kind, LookupKind.dictionaryMatch, reason: 'Missing ASL entry for $word');
    }

    final fallback = AslReferenceCatalog.lookup('Ria');
    expect(fallback.kind, LookupKind.fingerspellingFallback);
    expect(fallback.fingerspelling.map((t) => t.character).toList(), ['R', 'I', 'A']);

    final disabled = AslReferenceCatalog.lookup(
      'Ria',
      allowFingerspellingFallback: false,
    );
    expect(disabled.kind, LookupKind.missing);
  });

  test('GestureMindController supports ASL mode, unbundled honesty, label formatting, and confirmAndSpeakCandidateSign', () async {
    AppVoice.resetForTest();
    final spoken = <String>[];
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};
    addTearDown(AppVoice.resetForTest);

    final unbundledAsl = IslInferenceService(
      assetLoader: (_) async => null,
      assetPath: IslInferenceService.defaultAslAssetPath,
    );
    final controller = GestureMindController(
      islService: IslInferenceService(engine: _islTestEngine()),
      aslService: unbundledAsl,
    );

    await controller.setMode(GestureRecognitionMode.asl);
    expect(controller.mode, GestureRecognitionMode.asl);
    expect(controller.activeSignModelAvailable, isFalse);
    expect(controller.islModelAvailable, isFalse);
    expect(controller.islModelAvailability, IslModelAvailability.unavailable);

    // Format underscores and confirm + speak candidate cleanly.
    controller.setPendingCandidateForTest('thank_you');
    await controller.confirmAndSpeakCandidateSign(rate: 1.0);
    expect(controller.pendingCandidate, isNull);
    expect(controller.composedText, 'thank you');
    expect(spoken, ['thank you']);

    // ConversationMessage recognizes ASL channel and provenance.
    final aslMsg = ConversationMessage(
      id: 'asl-1',
      text: 'thank you',
      sender: 'non_speaking_user',
      channel: 'asl',
      createdAt: DateTime(2026, 11, 27),
    );
    expect(aslMsg.provenance, 'asl_confirmed');
    expect(aslMsg.provenanceLabel, 'Confirmed ASL');

    controller.dispose();
  });

  test('IslInferenceService loads real bundled isl-temporal-seq-v1 and asl-temporal-seq-v1 assets cleanly', () async {
    final sequence = TemporalSequenceResult(
      frames: List.generate(
        TemporalLandmarkBuffer.defaultMaxFrames,
        (_) => List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
      ),
      mask: List<double>.filled(TemporalLandmarkBuffer.defaultMaxFrames, 1.0),
    );
    final frameZeros = List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0);

    final islTemporal = IslInferenceService(
      assetPath: IslInferenceService.defaultTemporalAssetPath,
    );
    expect(await islTemporal.load(), IslModelAvailability.available);
    expect(islTemporal.modelVersion, 'isl-temporal-seq-v1');
    expect(islTemporal.labels.length, 50);
    final islPred = islTemporal.classify(
      frameFeatures: frameZeros,
      sequence: sequence,
      threshold: 0.001,
    );
    expect(islPred, isNotNull);
    expect(islPred!.unknown, isFalse);

    final aslTemporal = IslInferenceService(
      assetPath: IslInferenceService.defaultAslAssetPath,
    );
    expect(await aslTemporal.load(), IslModelAvailability.available);
    expect(aslTemporal.modelVersion, 'asl-temporal-seq-v1');
    expect(aslTemporal.labels.length, 36);
    final aslPred = aslTemporal.classify(
      frameFeatures: frameZeros,
      sequence: sequence,
      threshold: 0.001,
    );
    expect(aslPred, isNotNull);
    expect(aslPred!.unknown, isFalse);
  });

  test('IslPrototypeService loads real bundled isl-proto-encoder-v1 and asl-proto-encoder-v1 assets cleanly', () async {
    final sequence = TemporalSequenceResult(
      frames: List.generate(
        TemporalLandmarkBuffer.defaultMaxFrames,
        (_) => List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
      ),
      mask: List<double>.filled(TemporalLandmarkBuffer.defaultMaxFrames, 1.0),
    );

    final islProto = IslPrototypeService(
      assetPath: IslPrototypeService.defaultIslProtoAssetPath,
    );
    expect(await islProto.load(), IslModelAvailability.available);
    expect(islProto.modelVersion, 'isl-proto-encoder-v1');
    expect(islProto.prototypeCount, 50);
    final islProtoPred = islProto.classify(sequence, topK: 3, threshold: -1.0);
    expect(islProtoPred, isNotNull);
    expect(islProtoPred!.matches.length, 3);

    final aslProto = IslPrototypeService(
      assetPath: IslPrototypeService.defaultAslProtoAssetPath,
    );
    expect(await aslProto.load(), IslModelAvailability.available);
    expect(aslProto.modelVersion, 'asl-proto-encoder-v1');
    expect(aslProto.prototypeCount, 36);
    final aslProtoPred = aslProto.classify(sequence, topK: 3, threshold: -1.0);
    expect(aslProtoPred, isNotNull);
    expect(aslProtoPred!.matches.length, 3);
  });

  test('GestureMindController supports prototype10k Top-3 retrieval, confirmSpecificCandidate, and Two-Way Voice Bridge', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppFeedback.enabled = false;
    AppVoice.resetForTest();
    final spoken = <String>[];
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};
    addTearDown(() {
      AppVoice.resetForTest();
      debugDefaultTargetPlatformOverride = null;
    });

    const inputSize =
        TemporalLandmarkBuffer.defaultMaxFrames * BimanualFeatureExtractor.featureDim;
    final w1 = List<List<double>>.generate(
      inputSize,
      (i) => List<double>.generate(4, (j) => i == j ? 1.0 : 0.0),
    );
    final w2 = List<List<double>>.generate(
      4,
      (i) => List<double>.generate(4, (j) => i == j ? 1.0 : 0.0),
    );
    final protoManifest = IslPrototypeService.buildTestManifest(
      modelVersion: 'isl-proto-test-v1',
      inputSize: inputSize,
      embeddingDim: 4,
      encoderLayers: [
        {
          'units': 4,
          'activation': 'relu',
          'weights': w1,
          'biases': [1.0, 0.0, 0.0, 0.0],
        },
        {
          'units': 4,
          'activation': 'linear',
          'weights': w2,
          'biases': [0.0, 0.0, 0.0, 0.0],
        },
      ],
      labels: const ['NAMASTE', 'THANK_YOU', 'HELP'],
      sourceTags: const ['include50', 'include50', 'include50'],
      prototypes: const [
        [1.0, 0.0, 0.0, 0.0],
        [0.9, 0.43589, 0.0, 0.0],
        [0.8, 0.0, 0.6, 0.0],
      ],
    );

    const camDesc = CameraDescription(
      name: 'front',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 0,
    );
    final fakeSpeech = _FakeSpeechRecognizer();

    final controller = GestureMindController(
      islProtoService: IslPrototypeService(manifest: protoManifest),
      aslProtoService: IslPrototypeService(manifest: protoManifest),
      speechRecognizer: fakeSpeech,
      microphonePermission: () async => true,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [camDesc],
      cameraFactory: (_) => _FakeCam(camDesc),
      landmarkerFactory: () async => _FakeLandmarker(),
      initialMode: GestureRecognitionMode.isl,
      initialIslTaskMode: IslTaskMode.prototype10k,
      confidenceThreshold: 0.5,
    );

    await controller.start();
    expect(controller.islModelAvailable, isTrue);
    expect(controller.islModelVersion, 'isl-proto-test-v1');

    final hand = [
      for (var i = 0; i < 21; i++)
        NormalizedLandmark(x: 0.4 + i * 0.005, y: 0.5, z: 0.0),
    ];
    controller.processResultForTest(
      HandLandmarkerResult(
        handedness: const [
          [MediaPipeCategory(score: 0.9, index: 0, categoryName: 'Right')],
        ],
        handLandmarks: [hand],
        handWorldLandmarks: const [[]],
        imageWidth: 640,
        imageHeight: 480,
      ),
    );

    expect(controller.topSignMatches.length, 3);
    expect(controller.topSignMatches.first.label, 'NAMASTE');
    expect(controller.prediction?.label, 'NAMASTE');

    // Confirm and speak a specific Top-3 candidate (#2).
    controller.confirmSpecificCandidate('THANK_YOU', speak: true, rate: 1.0);
    await pumpEventQueue();
    expect(controller.composedText, 'THANK YOU');
    expect(spoken, ['THANK YOU']);
    expect(controller.bridgeTurns.length, 1);
    expect(controller.bridgeTurns.first.role, 'signer');
    expect(controller.bridgeTurns.first.text, 'THANK YOU');

    // Hearing speaker replies by voice via fake SpeechRecognizer.
    await controller.startHearingVoiceReply();
    expect(fakeSpeech.started, isTrue);
    expect(controller.isHearingMicListening, isTrue);

    fakeSpeech.emitResult('Need water', finalResult: false);
    await Future<void>.delayed(Duration.zero);
    expect(controller.hearingLiveTranscript, 'Need water');
    expect(controller.bridgeTurns.length, 1);

    fakeSpeech.emitResult('Need water please', finalResult: true);
    await Future<void>.delayed(Duration.zero);
    await controller.stopHearingVoiceReply();
    expect(controller.isHearingMicListening, isFalse);
    expect(controller.bridgeTurns.length, 2);
    expect(controller.bridgeTurns.last.role, 'speaker');
    expect(controller.bridgeTurns.last.text, 'Need water please');

    // Switching to ASL prototype mode works cleanly too.
    await controller.setMode(GestureRecognitionMode.asl);
    await controller.setAslTaskMode(AslTaskMode.prototypeIndex);
    expect(controller.aslTaskMode, AslTaskMode.prototypeIndex);
    expect(controller.islModelAvailable, isTrue);
    expect(controller.topSignMatches, isEmpty);

    controller.dispose();
  });
}
