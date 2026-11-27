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
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_learning_store.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_controller.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_screen.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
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
}