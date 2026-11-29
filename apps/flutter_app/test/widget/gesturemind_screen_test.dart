import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/gesturemind/data/cloud_isl_service.dart';
import 'package:neurosense_x/features/gesturemind/data/continuous_translation_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_learning_store.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart';
import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_landmark_buffer.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_controller.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_screen.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';
import 'package:neurosense_x/shared/widgets/confidence_meter.dart';
import 'package:neurosense_x/shared/widgets/state_view.dart';
import 'package:neurosense_x/shared/widgets/status_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeCameraController extends CameraController {
  FakeCameraController(CameraDescription description)
      : super(description, ResolutionPreset.medium) {
    value = CameraValue.uninitialized(description).copyWith(
      isInitialized: true,
      previewSize: const Size(640, 480),
      deviceOrientation: DeviceOrientation.portraitUp,
    );
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Colors.black);
}

class FakeScreenCameraSession implements GestureCameraSession {
  FakeScreenCameraSession(this._controller);

  final FakeCameraController _controller;

  @override
  CameraController? get controller => _controller;

  @override
  CameraDescription get description => _controller.description;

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

class _StubLandmarker implements HandLandmarkerSession {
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

class _StubPoseLandmarker implements PoseLandmarkerSession {
  @override
  Stream<PoseLandmarkerResult> get results => const Stream.empty();

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {}

  @override
  Future<void> dispose() async {}
}

class _FakeBridgeSpeechRecognizer implements SpeechRecognizer {
  final StreamController<SpeechEvent> _results =
      StreamController<SpeechEvent>.broadcast();
  final StreamController<String> _errors =
      StreamController<String>.broadcast();
  final StreamController<String> _statuses =
      StreamController<String>.broadcast();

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
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  void emit(String text, {bool finalResult = false}) {
    _results.add(SpeechEvent(text: text, finalResult: finalResult));
  }

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }
}

MlpEngine testEngine({required double biasTwoUp, required double biasNoGesture}) {
  final weights = List<List<double>>.generate(42, (_) => [0.0, 0.0]);
  return MlpEngine(
    parseManifest({
      'format_version': 1,
      'model_version': 'screen-test',
      'name': 'screen-test',
      'input': {
        'name': 'landmarks',
        'size': 42,
        'normalization': {
          'mean': List<double>.filled(42, 0.0),
          'std': List<double>.filled(42, 1.0),
        },
      },
      'layers': [
        {
          'type': 'dense',
          'units': 2,
          'activation': 'softmax',
          'weights': weights,
          'biases': [biasTwoUp, biasNoGesture],
        },
      ],
      'output': {
        'activation': 'softmax',
        'labels': ['two_up', 'no_gesture'],
      },
      'metrics': {},
    }),
  );
}

List<NormalizedLandmark> dummyHand() => [
      for (var i = 0; i < 21; i++)
        const NormalizedLandmark(x: 0.5, y: 0.5, z: 0.0),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const desc = CameraDescription(
    name: 'front',
    lensDirection: CameraLensDirection.front,
    sensorOrientation: 270,
  );

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppVoice.resetForTest();
  });

  tearDown(() {
    AppVoice.resetForTest();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('permission denial renders PermissionState', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = GestureMindController(
        cameraPermission: () async => false,
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: GestureMindScreen(controller: controller)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PermissionState), findsOneWidget);
      expect(find.text('Camera permission needed'), findsOneWidget);
      expect(find.text('Open system settings'), findsOneWidget);
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('shows honest ISL distinction, threshold when prediction is null, and Wrap at 2.0x scale',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spoken = <String>[];
      AppVoice.speakerOverride = (msg) async => spoken.add(msg);
      AppVoice.stopOverride = () async {};
      AppVoice.rateOverride = (_) async {};

      final fakeCamera = FakeCameraController(desc);
      final controller = GestureMindController(
        engine: testEngine(biasTwoUp: 6.0, biasNoGesture: -6.0),
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(body: GestureMindScreen(controller: controller)),
            ),
          ),
        ),
      );
      await tester.pump();

      // Honest distinction & Threshold button visible even before first hand.
      expect(
        find.textContaining('10 active generic single-hand gestures (+ no_gesture negative class)'),
        findsWidgets,
      );
      expect(find.text('Threshold 60%'), findsOneWidget);

      // Emit valid 'two_up' prediction.
      controller.processResultForTest(
        HandLandmarkerResult(
          handedness: const [[]],
          handLandmarks: [dummyHand()],
          handWorldLandmarks: const [[]],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      await tester.pump();

      expect(find.text('two up'), findsOneWidget);
      final speakButton = find.widgetWithText(FilledButton, 'Speak');
      expect(speakButton, findsOneWidget);
      await tester.ensureVisible(speakButton);
      await tester.tap(speakButton);
      await tester.pumpAndSettle();
      expect(spoken, ['two up']);

      await fakeCamera.dispose();
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('no_gesture renders No active gesture / Unknown with warning pill and disabled Speak',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final fakeCamera = FakeCameraController(desc);
      final controller = GestureMindController(
        engine: testEngine(biasTwoUp: -6.0, biasNoGesture: 6.0),
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: GestureMindScreen(controller: controller)),
          ),
        ),
      );

      controller.processResultForTest(
        HandLandmarkerResult(
          handedness: const [[]],
          handLandmarks: [dummyHand()],
          handWorldLandmarks: const [[]],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      await tester.pump();

      expect(find.text('No active gesture / Unknown'), findsOneWidget);
      expect(find.byType(StatusPill), findsOneWidget);
      expect(find.byType(ConfidenceMeter), findsOneWidget);
      final speakBtn = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Speak'));
      expect(speakBtn.onPressed, isNull);

      await fakeCamera.dispose();
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('ISL mode shows honest unavailable state, composer sends to SharedContext, and Reference/Learn tabs work',
      (tester) async {
    debugDefaultTargetPlatformOverride = null;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final controller = GestureMindController(
      islService: IslInferenceService(assetLoader: (_) async => null),
    );
    final learningStore = InMemoryIslLearningStore();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPreferencesProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: GestureMindScreen(
              controller: controller,
              learningStore: learningStore,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to ISL mode.
    await tester.tap(find.text('ISL'));
    await tester.pumpAndSettle();
    expect(find.text('ISL Recognition Model Unavailable'), findsOneWidget);
    expect(find.text('ISL Text & Speech Composer'), findsOneWidget);

    // Append text and send to SharedContext.
    final wordField = find.widgetWithText(TextField, 'Append sign or word');
    await tester.ensureVisible(wordField);
    await tester.enterText(wordField, 'HELP');
    final appendBtn = find.text('Append');
    await tester.ensureVisible(appendBtn);
    await tester.tap(appendBtn);
    await tester.pump();
    expect(find.text('HELP'), findsOneWidget);

    final sendBtn = find.widgetWithText(FilledButton, 'Send to SharedContext');
    await tester.ensureVisible(sendBtn);
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    final savedMessages = await PreferencesConversationStore(prefs).load();
    expect(savedMessages.length, 1);
    expect(savedMessages.first.text, 'HELP');
    expect(savedMessages.first.channel, 'isl');
    expect(savedMessages.first.provenance, 'isl_confirmed');

    // Switch to Reference tab and perform lookup + fingerspelling fallback.
    final refTab = find.text('Reference');
    await tester.ensureVisible(refTab);
    await tester.tap(refTab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Full ISL Grammar Translation: Not available'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Look up word, letter, or number in ISL'),
      'Ria',
    );
    await tester.pumpAndSettle();
    expect(find.text('Fingerspelling'), findsOneWidget);

    // Switch to Learn tab and mark a sign practiced.
    final learnTab = find.text('Learn');
    await tester.ensureVisible(learnTab);
    await tester.tap(learnTab);
    await tester.pumpAndSettle();
    expect(find.text('ISL Learning Center'), findsOneWidget);
    final markButtons = find.text('Mark practiced');
    expect(markButtons, findsWidgets);
    await tester.ensureVisible(markButtons.first);
    await tester.tap(markButtons.first);
    await tester.pumpAndSettle();
    expect(await learningStore.loadPracticedIds(), isNotEmpty);

    controller.dispose();
  });

  testWidgets('pendingGestureMindSectionProvider and pendingIslLookupQueryProvider open Reference lookup',
      (tester) async {
    debugDefaultTargetPlatformOverride = null;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final controller = GestureMindController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPreferencesProvider.overrideWithValue(prefs),
          pendingGestureMindSectionProvider.overrideWith((ref) => 'reference'),
          pendingIslLookupQueryProvider.overrideWith((ref) => 'Water'),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: GestureMindScreen(
              controller: controller,
              learningStore: InMemoryIslLearningStore(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Dictionary Lookup'), findsOneWidget);
    expect(find.text('Water'), findsWidgets);
    controller.dispose();
  });

  testWidgets('ASL mode shows honest unavailable state, Quick Phrases, Confirm & Speak, SharedContext handoff, and ASL Reference/Learn',
      (tester) async {
    debugDefaultTargetPlatformOverride = null;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final spoken = <String>[];
    AppVoice.speakerOverride = (msg) async => spoken.add(msg);
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};

    final controller = GestureMindController(
      islService: IslInferenceService(assetLoader: (_) async => null),
      aslService: IslInferenceService(
        assetLoader: (_) async => null,
        assetPath: IslInferenceService.defaultAslAssetPath,
      ),
    );
    final learningStore = InMemoryIslLearningStore();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPreferencesProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: GestureMindScreen(
              controller: controller,
              learningStore: learningStore,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to ASL mode.
    await tester.tap(find.text('ASL'));
    await tester.pumpAndSettle();
    expect(find.text('ASL Recognition Model Unavailable'), findsOneWidget);
    expect(find.text('ASL Text & Speech Composer'), findsOneWidget);
    expect(find.text('ASL model not bundled'), findsOneWidget);
    expect(find.text('A–Z / 0–9'), findsNothing);
    expect(find.text('Words (INCLUDE-50)'), findsNothing);

    // Quick Phrases row appends to composer.
    final quickDoctor = find.widgetWithText(InputChip, 'Doctor');
    await tester.ensureVisible(quickDoctor);
    await tester.tap(quickDoctor);
    await tester.pump();
    expect(find.text('Doctor'), findsWidgets);

    // Candidate sign supports Confirm & Speak.
    controller.setPendingCandidateForTest('thank_you');
    await tester.pump();
    final confirmSpeak = find.widgetWithText(FilledButton, 'Confirm & Speak');
    expect(confirmSpeak, findsOneWidget);
    await tester.ensureVisible(confirmSpeak);
    await tester.tap(confirmSpeak);
    await tester.pumpAndSettle();
    expect(spoken, contains('thank you'));
    expect(controller.composedText, 'Doctor thank you');

    // Send confirmed ASL text to SharedContext.
    final sendBtn = find.widgetWithText(FilledButton, 'Send to SharedContext');
    await tester.ensureVisible(sendBtn);
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    final savedMessages = await PreferencesConversationStore(prefs).load();
    expect(savedMessages.length, 1);
    expect(savedMessages.first.text, 'Doctor thank you');
    expect(savedMessages.first.channel, 'asl');
    expect(savedMessages.first.provenance, 'asl_confirmed');
    expect(savedMessages.first.provenanceLabel, 'Confirmed ASL');

    // Reference tab auto-selected ASL after Live ASL mode and can toggle ISL/ASL.
    final refTab = find.text('Reference');
    await tester.ensureVisible(refTab);
    await tester.tap(refTab);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Full ASL Grammar Translation: Not available'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextField, 'Look up word, letter, or number in ASL'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Look up word, letter, or number in ASL'),
      'Bathroom',
    );
    await tester.pumpAndSettle();
    expect(find.text('Dictionary Lookup'), findsOneWidget);
    final addToComposerBtn = find.widgetWithText(OutlinedButton, 'Add to Composer').first;
    await tester.ensureVisible(addToComposerBtn);
    await tester.tap(addToComposerBtn);
    await tester.pumpAndSettle();
    expect(controller.composedText, contains('Bathroom'));

    // Learn tab displays ASL Learning Center.
    final learnTab = find.text('Learn');
    await tester.ensureVisible(learnTab);
    await tester.tap(learnTab);
    await tester.pumpAndSettle();
    expect(find.text('ASL Learning Center'), findsOneWidget);
    expect(find.text('0 / 72 practiced'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('10K Prototype Top-3 chips and Two-Way Hearing <-> Signer Bridge work cleanly at 360x780 2.0x textScale',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spoken = <String>[];
      AppVoice.speakerOverride = (msg) async => spoken.add(msg);
      AppVoice.stopOverride = () async {};
      AppVoice.rateOverride = (_) async {};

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
        modelVersion: 'isl-proto-ui-v1',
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
        labels: const ['NAMASTE', 'HELP', 'WATER'],
        sourceTags: const ['include50', 'include50', 'include50'],
        prototypes: const [
          [1.0, 0.0, 0.0, 0.0],
          [0.9, 0.43589, 0.0, 0.0],
          [0.8, 0.0, 0.6, 0.0],
        ],
      );

      final fakeCamera = FakeCameraController(desc);
      final fakeSpeech = _FakeBridgeSpeechRecognizer();
      final controller = GestureMindController(
        islProtoService: IslPrototypeService(manifest: protoManifest),
        aslProtoService: IslPrototypeService(manifest: protoManifest),
        speechRecognizer: fakeSpeech,
        microphonePermission: () async => true,
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
        initialMode: GestureRecognitionMode.isl,
        initialIslTaskMode: IslTaskMode.prototype10k,
        confidenceThreshold: 0.5,
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialPreferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(
                body: GestureMindScreen(
                  controller: controller,
                  learningStore: InMemoryIslLearningStore(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('10K Prototype'), findsOneWidget);
      expect(find.text('Hearing Speaker <-> Signer'), findsOneWidget);

      // Emit hand frame to populate Top-3 Sign Candidates.
      controller.processResultForTest(
        HandLandmarkerResult(
          handedness: const [
            [MediaPipeCategory(score: 0.9, index: 0, categoryName: 'Right')],
          ],
          handLandmarks: [dummyHand()],
          handWorldLandmarks: const [[]],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      await tester.pump();

      expect(find.text('Top-3 Sign Candidates'), findsOneWidget);
      final helpChip = find.widgetWithText(InputChip, 'HELP 90%');
      expect(helpChip, findsOneWidget);
      await tester.ensureVisible(helpChip);
      await tester.tap(helpChip);
      await tester.pump();
      expect(controller.composedText, 'HELP');

      // Speak composed text to record Signer turn.
      final speakTextBtn = find.widgetWithText(FilledButton, 'Speak text');
      await tester.ensureVisible(speakTextBtn);
      await tester.tap(speakTextBtn);
      await tester.pumpAndSettle();
      expect(spoken, ['HELP']);

      // Tap Reply by Voice (Mic) and emit a hearing speaker phrase matching catalog words.
      final micBtn = find.widgetWithText(FilledButton, 'Reply by Voice (Mic)');
      await tester.ensureVisible(micBtn);
      await tester.tap(micBtn);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, 'Stop Listening'), findsOneWidget);
      fakeSpeech.emit('Help water Ria', finalResult: true);
      await tester.pumpAndSettle();

      expect(find.text('Help water Ria'), findsWidgets);
      expect(find.text('Auto ISL Sign Guide'), findsOneWidget);
      expect(find.textContaining('Fingerspell "Ria"'), findsOneWidget);
      expect(find.text('Recent Two-Way Turns'), findsOneWidget);
      expect(find.text('Signer (ISL)'), findsOneWidget);
      expect(find.text('Hearing Speaker'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await fakeCamera.dispose();
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('camera preview occupies full width and 55-70% height in portrait and supports full-screen + settings sheet',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeCamera = FakeCameraController(desc);
      final controller = GestureMindController(
        engine: testEngine(biasTwoUp: 6.0, biasNoGesture: -6.0),
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: Scaffold(body: GestureMindScreen(controller: controller)),
          ),
        ),
      );
      await tester.pump();

      final viewportBox = find.byKey(const ValueKey('gesturemind_camera_viewport_box'));
      expect(viewportBox, findsOneWidget);
      final rect = tester.getRect(viewportBox);
      expect(rect.width, greaterThanOrEqualTo(340.0));
      expect(rect.height / 780.0, inInclusiveRange(0.54, 0.72));

      // Landmark/prediction stream updates do not recreate CameraPreview.
      final cameraBefore = tester.widget<CameraPreview>(find.byType(CameraPreview));
      for (var i = 0; i < 10; i++) {
        controller.processResultForTest(
          HandLandmarkerResult(
            handedness: const [[]],
            handLandmarks: [dummyHand()],
            handWorldLandmarks: const [[]],
            imageWidth: 640,
            imageHeight: 480,
          ),
        );
      }
      await tester.pump();
      final cameraAfter = tester.widget<CameraPreview>(find.byType(CameraPreview));
      expect(identical(cameraBefore, cameraAfter), isTrue);

      // Open and close Full-Screen Preview.
      await tester.tap(find.byTooltip('Open full screen preview'));
      await tester.pumpAndSettle();
      expect(find.text('Exit full screen'), findsOneWidget);
      await tester.tap(find.text('Exit full screen'));
      await tester.pumpAndSettle();
      expect(find.text('Exit full screen'), findsNothing);

      // Open Advanced Settings & Diagnostics sheet.
      await tester.tap(find.byTooltip('GestureMind settings and diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('GestureMind Settings & Diagnostics'), findsOneWidget);
      expect(find.text('Live Pipeline Diagnostics'), findsOneWidget);
      expect(find.text('Show signing framing guide'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await fakeCamera.dispose();
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('landscape tablet layout renders wide camera preview without overflow',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.physicalSize = const Size(960, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeCamera = FakeCameraController(desc);
      final controller = GestureMindController(
        engine: testEngine(biasTwoUp: 6.0, biasNoGesture: -6.0),
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: Scaffold(body: GestureMindScreen(controller: controller)),
          ),
        ),
      );
      await tester.pump();

      final previewRect = tester.getRect(find.byType(CameraPreview));
      expect(previewRect.width, greaterThanOrEqualTo(300.0));
      expect(previewRect.height, greaterThanOrEqualTo(350.0));
      expect(tester.takeException(), isNull);

      await fakeCamera.dispose();
      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('short landscape phone (780x360 at 2.0x scale) and small portrait phone (320x568) render without overflow',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      for (final scenario in const [
        (size: Size(780, 360), scale: 2.0),
        (size: Size(320, 568), scale: 1.5),
      ]) {
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1.0;

        final fakeCamera = FakeCameraController(desc);
        final controller = GestureMindController(
          engine: testEngine(biasTwoUp: 6.0, biasNoGesture: -6.0),
          cameraPermission: () async => true,
          cameraEnumerator: () async => [desc],
          cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
          landmarkerFactory: () async => _StubLandmarker(),
        );
        await controller.start();

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData(splashFactory: InkRipple.splashFactory),
              home: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(scenario.scale),
                ),
                child: Scaffold(body: GestureMindScreen(controller: controller)),
              ),
            ),
          ),
        );
        await tester.pump();

        final viewportBox = find.byKey(
          const ValueKey('gesturemind_camera_viewport_box'),
        );
        expect(viewportBox, findsOneWidget);
        final rect = tester.getRect(viewportBox);
        expect(rect.width, greaterThanOrEqualTo(scenario.size.width - 32.0));
        expect(tester.takeException(), isNull);

        await fakeCamera.dispose();
        controller.dispose();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Live ISL Conversation displays honest unavailable state when unbundled and translates cleanly at 2.0x textScale with mock backend',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    try {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Unbundled continuous model state.
      final unavailController = GestureMindController(
        continuousTranslationService: ContinuousIslTranslationService(
          assetLoader: (_) async => null,
        ),
        initialMode: GestureRecognitionMode.islConversation,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(
                body: GestureMindScreen(controller: unavailController),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('LIVE ENGLISH TRANSLATION'), findsOneWidget);
      expect(find.textContaining('Model Unavailable'), findsWidgets);
      expect(tester.takeException(), isNull);
      unavailController.dispose();

      // 2. Mock continuous translation backend with camera active + 2.0x textScale.
      final fakeCamera = FakeCameraController(desc);
      final convController = GestureMindController(
        continuousTranslationService: ContinuousIslTranslationService(
          backend: _WidgetContinuousBackend(),
        ),
        initialMode: GestureRecognitionMode.islConversation,
        cameraPermission: () async => true,
        cameraEnumerator: () async => [desc],
        cameraFactory: (_) => FakeScreenCameraSession(fakeCamera),
        landmarkerFactory: () async => _StubLandmarker(),
        poseLandmarkerFactory: () async => _StubPoseLandmarker(),
      );
      // This test exercises the explicit offline fallback, not the default
      // open-vocabulary engine.
      convController.setIslEngine(GestureIslEngine.offline);
      await convController.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(
                body: GestureMindScreen(controller: convController),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      convController.processConversationInferenceForTest(
        hands: [
          HandObservation.fromMediaPipe(dummyHand(), 'Right'),
        ],
        timestampMs: 250,
        observedTokens: const ['NEED', 'DOCTOR'],
      );
      await tester.pump();

      expect(find.text('Please call a doctor.'), findsOneWidget);
      // Raw sign tokens are hidden by default.
      expect(find.text('NEED'), findsNothing);
      expect(tester.takeException(), isNull);

      // Navigate to Video section and verify local-only disclosure & UI controls.
      await tester.ensureVisible(find.text('Video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();
      expect(find.text('Recorded ISL Video Translation'), findsOneWidget);
      expect(find.text('On-Device Only · No Upload'), findsOneWidget);
      expect(find.text('Translate Local Video'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await fakeCamera.dispose();
      convController.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

class _WidgetContinuousBackend implements ContinuousTranslationBackend {
  @override
  String get modelVersion => 'widget-test-continuous-v1';

  @override
  List<String> get supportedDomains => const ['medical'];

  @override
  ContinuousTranslationResult? translateSequence({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) {
    return ContinuousTranslationResult(
      englishText: 'Please call a doctor.',
      signTokens: const ['NEED', 'DOCTOR'],
      confidence: 0.94,
      isUncertain: false,
      isPartial: isPartial,
      modelVersion: modelVersion,
    );
  }
}