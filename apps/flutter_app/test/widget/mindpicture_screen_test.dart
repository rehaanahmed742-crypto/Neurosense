import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/features/biosense/data/biosense_vision_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart'
    show encodeFloat16;
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/mindpicture/data/ocr_text_service.dart';
import 'package:neurosense_x/features/mindpicture/data/open_vocab_vision.dart';
import 'package:neurosense_x/features/mindpicture/domain/visual_assist_analyzers.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_controller.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/visualmemory/data/observation.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/shared/widgets/state_view.dart';

class _WidgetFakeDetector implements ObjectDetectorService {
  int initializeCalls = 0;
  int detectCalls = 0;
  Future<DetectionResult> Function(String imagePath)? onDetect;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<DetectionResult> detect(String imagePath) async {
    detectCalls++;
    if (onDetect != null) return onDetect!(imagePath);
    return const DetectionResult(
      objects: [
        DetectedObject(
          label: 'chair',
          score: 0.92,
          left: 100,
          top: 120,
          right: 300,
          bottom: 400,
        ),
      ],
      imageWidth: 1080,
      imageHeight: 1920,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _WidgetFakeCapture implements ImageCapture {
  int initializeCalls = 0;
  int captureCalls = 0;
  Future<void> Function()? onInitialize;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (onInitialize != null) await onInitialize!();
  }

  @override
  Future<String> capture() async {
    captureCalls++;
    return '/tmp/non_existent_widget_test_capture.jpg';
  }

  @override
  Object? get previewController => null;

  @override
  Future<void> dispose() async {}
}

Widget _wrap(MindPictureController controller) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData(splashFactory: InkRipple.splashFactory),
      home: Scaffold(
        body: MindPictureScreen(controller: controller),
      ),
    ),
  );
}

void main() {
  testWidgets('renders CustomPaint bounding-box overlay in aspect-matched frame when detections exist',
      (tester) async {
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: _WidgetFakeCapture(),
    );
    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    final overlayFinder = find.byKey(const ValueKey('mindpicture_detection_overlay'));
    expect(overlayFinder, findsOneWidget);
    expect(tester.widget<CustomPaint>(overlayFinder).painter, isNotNull);

    final aspectRatio = tester.widget<AspectRatio>(
      find.ancestor(of: overlayFinder, matching: find.byType(AspectRatio)),
    );
    expect(aspectRatio.aspectRatio, closeTo(1080 / 1920, 0.0001));
    expect(find.text('chair (0.92)'), findsOneWidget);
    expect(find.text('left side of the image'), findsOneWidget);

    // Honest non-distance wording only; never claim distance measurements.
    final allText = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .join(' ')
        .toLowerCase();
    expect(allText, isNot(contains('meters away')));
    expect(allText, isNot(contains('feet away')));
    expect(allText, isNot(contains('cm away')));
    expect(allText, contains('not distances'));

    controller.dispose();
  });

  testWidgets('shows non-destructive analysing indicator and disables duplicate capture while busy',
      (tester) async {
    final completer = Completer<DetectionResult>();
    final detector = _WidgetFakeDetector()..onDetect = (_) => completer.future;
    final capture = _WidgetFakeCapture();
    final controller = MindPictureController(detector: detector, capture: capture);

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pump();

    expect(find.text('Analysing image...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byType(LoadingState), findsNothing);
    expect(find.text('MindPicture'), findsOneWidget);

    final captureButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Capture and analyse'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(captureButton.onPressed, isNull);

    // Attempting duplicate tap while analyzing does not trigger a second capture.
    await tester.tap(find.text('Capture and analyse'), warnIfMissed: false);
    await tester.pump();
    expect(capture.captureCalls, 1);

    completer.complete(
      const DetectionResult(
        objects: [
          DetectedObject(
            label: 'laptop',
            score: 0.85,
            left: 200,
            top: 100,
            right: 440,
            bottom: 300,
          ),
        ],
        imageWidth: 640,
        imageHeight: 480,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('laptop (0.85)'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('empty detection shows explicit card and keeps Clear and Read result aloud visible',
      (tester) async {
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [],
            imageWidth: 800,
            imageHeight: 600,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: _WidgetFakeCapture(),
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    expect(find.text('No supported objects detected'), findsOneWidget);
    expect(find.byKey(const ValueKey('mindpicture_detection_overlay')), findsNothing);
    expect(find.text('Read result aloud'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);

    final clearButton = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Clear'), matching: find.byType(OutlinedButton)),
    );
    final readButton = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Read result aloud'), matching: find.byType(OutlinedButton)),
    );
    expect(clearButton.onPressed, isNotNull);
    expect(readButton.onPressed, isNotNull);

    await tester.ensureVisible(find.text('Clear'));
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(
      find.text('No detection results yet. Capture an image to see supported objects.'),
      findsOneWidget,
    );

    controller.dispose();
  });

  testWidgets('timeout error shows Retry and retries capture/analysis without re-initializing',
      (tester) async {
    var shouldTimeout = true;
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async {
        if (shouldTimeout) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return const DetectionResult(
          objects: [
            DetectedObject(
              label: 'bottle',
              score: 0.91,
              left: 50,
              top: 50,
              right: 150,
              bottom: 300,
            ),
          ],
          imageWidth: 640,
          imageHeight: 480,
        );
      };
    final capture = _WidgetFakeCapture();
    final controller = MindPictureController(
      detector: detector,
      capture: capture,
      operationTimeout: const Duration(milliseconds: 30),
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.byType(ErrorState), findsOneWidget);
    expect(find.text('Operation timed out. Please try again.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Back to camera'), findsOneWidget);

    shouldTimeout = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(detector.initializeCalls, 1);
    expect(capture.captureCalls, 2);
    expect(find.text('bottle (0.91)'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('permission denial renders PermissionState with grant and settings actions',
      (tester) async {
    final capture = _WidgetFakeCapture()
      ..onInitialize = () async => throw const CameraPermissionException('Camera permission denied');
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: capture,
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    expect(find.byType(PermissionState), findsOneWidget);
    expect(find.text('Camera permission needed'), findsOneWidget);
    expect(find.text('Grant permission'), findsOneWidget);
    expect(find.text('Open system settings'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('displays deterministic sceneSummary and Save to VisualMemory persists confirmed observation',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [
              DetectedObject(
                label: 'chair',
                score: 0.92,
                left: 50,
                top: 100,
                right: 250,
                bottom: 400,
              ),
              DetectedObject(
                label: 'bottle',
                score: 0.84,
                left: 450,
                top: 120,
                right: 550,
                bottom: 320,
              ),
            ],
            imageWidth: 1000,
            imageHeight: 800,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: _WidgetFakeCapture(),
    );
    late WidgetRef capturedRef;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return MindPictureScreen(controller: controller);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_scene_summary')), findsOneWidget);
    expect(
      find.text(
        'Detected a chair on the left side of the image and a bottle in the middle of the image.',
      ),
      findsOneWidget,
    );

    final saveButtons = find.text('Save to VisualMemory');
    expect(saveButtons, findsNWidgets(2));
    await tester.ensureVisible(saveButtons.first);
    await tester.tap(saveButtons.first);
    await tester.pumpAndSettle();

    expect(find.text('Saved "chair" to VisualMemory.'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved = await PreferencesObservationStore(prefs).load();
    expect(saved.length, 1);
    expect(saved.single.objectName, 'chair');
    expect(saved.single.relativePosition, 'left side of the image');
    expect(saved.single.confidence, closeTo(0.92, 0.0001));
    expect(saved.single.sourceModule, 'mindpicture');
    expect(saved.single.category, 'Vision');
    expect(saved.single.provenance, 'user_confirmed');

    final events = capturedRef.read(appEventLogProvider);
    expect(events, hasLength(1));
    expect(events.single.eventType, 'observation_saved');
    expect(events.single.sourceModule, 'mindpicture');
    expect(events.single.modelVersion, 'efficientdet-lite0-fp32-v1');
    expect(events.single.userConfirmed, isTrue);

    controller.dispose();
  });

  testWidgets(
      'live mode shows Switch camera, Auto-speak, Teach this item, live surroundings, and handles 2.0x text scale without overflow',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final index = OpenVocabIndex.fromJsonString(
      jsonEncode({
        'labels': ['keys', 'goggles'],
        'embedding_dim': 4,
        'embeddings_f16_b64': base64Encode(
          Uint8List.fromList([
            encodeFloat16(1.0) & 0xFF,
            (encodeFloat16(1.0) >> 8) & 0xFF,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            encodeFloat16(1.0) & 0xFF,
            (encodeFloat16(1.0) >> 8) & 0xFF,
            0,
            0,
            0,
            0,
          ]),
        ),
      }),
    );

    final liveCapture = _WidgetFakeLiveCapture();
    final openVocab = _WidgetFakeOpenVocabService();
    final liveDetector = _WidgetFakeLiveDetector();
    final memoryStore = InMemoryPersonalObjectStore();

    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: liveCapture,
      openVocab: openVocab,
      vocabIndex: index,
      personalMemory: memoryStore,
      liveDetector: liveDetector,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: MindPictureScreen(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Live · Back'), findsOneWidget);
    expect(find.byKey(const ValueKey('mindpicture_switch_camera')), findsOneWidget);
    expect(find.text('Auto-speak live surroundings'), findsOneWidget);
    expect(find.text('Teach this item'), findsOneWidget);
    expect(find.text('Live surroundings'), findsOneWidget);

    // Emit a live YUV frame -> MobileCLIP detects 'keys' without tapping Capture.
    liveCapture.emitFrame(_widgetYuvFrame());
    await tester.pumpAndSettle();

    expect(find.textContaining('keys'), findsWidgets);
    expect(find.text('Read result aloud'), findsOneWidget);

    // Switch camera flips Live · Back -> Live · Front.
    await tester.tap(find.byKey(const ValueKey('mindpicture_switch_camera')));
    await tester.pumpAndSettle();
    expect(find.text('Live · Front'), findsOneWidget);

    // Re-emit a frame so embedding is populated on front camera, then teach item.
    liveCapture.emitFrame(_widgetYuvFrame());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Teach this item'));
    await tester.tap(find.text('Teach this item'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'My House Keys');
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();

    expect(find.text('Taught personal items'), findsOneWidget);
    expect(find.text('My House Keys'), findsWidgets);
    expect(find.text('Learned "My House Keys" for offline recognition.'), findsOneWidget);

    // Toggle Auto-speak switch cleanly.
    await tester.ensureVisible(find.text('Auto-speak live surroundings'));
    await tester.tap(find.text('Auto-speak live surroundings'));
    await tester.pumpAndSettle();
    expect(controller.autoSpeakEnabled, isFalse);

    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets(
      'Book / Document Text card renders OCR text, Read text aloud, Copy, Save, and Read book / text mode switch at 2.0x text scale',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppVoice.resetForTest();
    addTearDown(AppVoice.resetForTest);

    final spoken = <String>[];
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};

    final liveCapture = _WidgetFakeLiveCapture();
    final ocrService = _WidgetFakeTextOcrService();
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: liveCapture,
      openVocab: _WidgetFakeOpenVocabService(),
      vocabIndex: OpenVocabIndex.empty(embeddingDim: 4),
      personalMemory: InMemoryPersonalObjectStore(),
      liveDetector: _WidgetFakeLiveDetector(),
      ocrService: ocrService,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: MindPictureScreen(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Read book / text mode via SegmentedButton.
    expect(find.byKey(const ValueKey('mindpicture_assist_mode')), findsOneWidget);
    await tester.tap(find.text('Read book / text'));
    await tester.pumpAndSettle();
    expect(controller.assistMode, VisionAssistMode.readBookText);

    // Emit a frame so OCR picks up book text.
    liveCapture.emitFrame(_widgetYuvFrame());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_book_text_card')), findsOneWidget);
    expect(find.text('Book / Document Text'), findsOneWidget);
    expect(find.text('Chapter One\nAccessible technology.'), findsOneWidget);
    expect(find.text('Read text aloud'), findsOneWidget);
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Save text to VisualMemory'), findsOneWidget);

    await tester.ensureVisible(find.text('Read text aloud'));
    await tester.tap(find.text('Read text aloud'));
    await tester.pumpAndSettle();
    expect(spoken, contains('Chapter One. Accessible technology.'));

    await tester.ensureVisible(find.text('Save text to VisualMemory'));
    await tester.tap(find.text('Save text to VisualMemory'));
    await tester.pumpAndSettle();
    expect(find.text('Saved text to VisualMemory.'), findsOneWidget);

    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets(
      'Find-My-Item status card, Light & Color chip, Medicine Expiry/Banknote highlights, and Advisory-only crosswalk banner render cleanly at 2.0x text scale',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppVoice.resetForTest();
    addTearDown(AppVoice.resetForTest);

    final spoken = <String>[];
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};

    final obsStore = InMemoryObservationStore();
    await obsStore.save([
      Observation(
        id: 'obs-keys',
        objectName: 'House keys',
        relativePosition: 'kitchen hook',
        confidence: 0.92,
        createdAt: DateTime.now().subtract(const Duration(minutes: 25)),
      ),
    ]);

    final liveCapture = _WidgetFakeLiveCapture();
    final ocrService = _WidgetFakeHighlightOcrService();
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: liveCapture,
      openVocab: _WidgetFakeOpenVocabService(),
      vocabIndex: OpenVocabIndex.empty(embeddingDim: 4),
      personalMemory: InMemoryPersonalObjectStore(),
      liveDetector: _WidgetFakeLiveDetector(),
      ocrService: ocrService,
      observationStore: obsStore,
    );

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: MindPictureScreen(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Emit live frame to populate OCR highlights + light/color readout.
    liveCapture.emitFrame(_neutralDarkWidgetYuvFrame());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_light_color_card')), findsOneWidget);
    expect(find.text('Check Light & Color'), findsOneWidget);
    await tester.ensureVisible(find.text('Check Light & Color'));
    await tester.tap(find.text('Check Light & Color'));
    await tester.pumpAndSettle();
    expect(spoken.last, contains('Room lights appear off or very dark'));

    // Medicine expiry & banknote highlights appear on Book / Document Text card.
    expect(find.byKey(const ValueKey('mindpicture_ocr_highlights')), findsOneWidget);
    expect(find.textContaining('Expiry: EXP 08/2028'), findsOneWidget);
    expect(find.textContaining('Price: MRP ₹500'), findsOneWidget);
    expect(find.textContaining('Banknote: Reserve Bank of India'), findsOneWidget);

    // Find-My-Item input looks up VisualMemory last-seen location.
    await tester.ensureVisible(find.byKey(const ValueKey('mindpicture_find_toggle')));
    await tester.tap(find.byKey(const ValueKey('mindpicture_find_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('mindpicture_find_input')),
      'House keys',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_find_status')), findsOneWidget);
    expect(
      find.textContaining('Last saved in VisualMemory: kitchen hook'),
      findsOneWidget,
    );

    // Advisory-only crosswalk signal banner renders exact disclaimer.
    controller.setCrosswalkAdvisoryForTest(
      const TrafficSignalAdvisory(
        state: CrosswalkSignalState.stopRed,
        label: 'Red stop signal detected',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_crosswalk_banner')), findsOneWidget);
    expect(find.text('Crosswalk Cue (Advisory Only)'), findsOneWidget);
    expect(find.text('Red stop signal detected'), findsOneWidget);
    expect(find.text(TrafficSignalAdvisory.defaultDisclaimer), findsOneWidget);

    expect(tester.takeException(), isNull);
    controller.dispose();
  });
}

class _WidgetFakeHighlightOcrService implements TextOcrService {
  @override
  Future<void> initialize() async {}

  @override
  Future<TextOcrResult?> recognizeFile(String imagePath) async =>
      const TextOcrResult(
        text: 'Reserve Bank of India\nEXP 08/2028\nMRP ₹500',
        blocks: ['Reserve Bank of India', 'EXP 08/2028', 'MRP ₹500'],
        inferenceMs: 22,
      );

  @override
  Future<TextOcrResult?> recognizeYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async =>
      const TextOcrResult(
        text: 'Reserve Bank of India\nEXP 08/2028\nMRP ₹500',
        blocks: ['Reserve Bank of India', 'EXP 08/2028', 'MRP ₹500'],
        inferenceMs: 22,
      );

  @override
  Future<void> dispose() async {}
}

class _WidgetFakeLiveCapture implements ImageCapture, LiveStreamImageCapture {
  bool _isStreaming = false;
  bool _isFront = false;
  void Function(CameraImage image)? _onAvailable;

  @override
  bool get isStreamingImages => _isStreaming;
  @override
  bool get canSwitchCamera => true;
  @override
  bool get isFrontCamera => _isFront;
  @override
  CameraLensDirection get lensDirection =>
      _isFront ? CameraLensDirection.front : CameraLensDirection.back;
  @override
  int get sensorOrientation => _isFront ? 270 : 90;
  @override
  DeviceOrientation get deviceOrientation => DeviceOrientation.portraitUp;
  @override
  Object? get previewController => null;

  @override
  Future<void> initialize() async {}
  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) async {
    _onAvailable = onAvailable;
    _isStreaming = true;
  }

  @override
  Future<void> stopImageStream() async {
    _isStreaming = false;
    _onAvailable = null;
  }

  @override
  Future<void> switchCamera() async {
    _isFront = !_isFront;
  }

  @override
  Future<String> capture() async => '/tmp/widget_live_capture.jpg';
  @override
  Future<void> dispose() async {
    _isStreaming = false;
    _onAvailable = null;
  }

  void emitFrame(CameraImage image) => _onAvailable?.call(image);
}

class _WidgetFakeOpenVocabService implements OpenVocabEmbeddingService {
  @override
  Future<void> initialize() async {}
  @override
  Future<List<double>?> embedFile(String imagePath) async => [1.0, 0.0, 0.0, 0.0];
  @override
  Future<List<double>?> embedYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async =>
      [1.0, 0.0, 0.0, 0.0];
  @override
  Future<void> dispose() async {}
}

class _WidgetFakeLiveDetector implements BioSenseLiveDetector {
  final StreamController<DetectionResult> _controller =
      StreamController<DetectionResult>.broadcast();

  @override
  Stream<DetectionResult> get results => _controller.stream;
  @override
  Future<void> initialize({RunningMode runningMode = RunningMode.liveStream}) async {}
  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {}
  @override
  Future<DetectionResult> detectFile(String imagePath, {int rotationDegrees = 0}) async =>
      const DetectionResult(objects: [], imageWidth: 0, imageHeight: 0);
  @override
  Future<void> dispose() async => _controller.close();
}

class _WidgetPlane implements Plane {
  _WidgetPlane(this.bytes, this.bytesPerRow);
  @override
  final Uint8List bytes;
  @override
  final int bytesPerRow;
  @override
  int? get bytesPerPixel => 1;
  @override
  int? get height => null;
  @override
  int? get width => null;
}

class _WidgetImageFormat implements ImageFormat {
  _WidgetImageFormat(this.group);
  @override
  final ImageFormatGroup group;
  @override
  dynamic get raw => group.name;
}

class _WidgetCameraImage implements CameraImage {
  _WidgetCameraImage({
    required this.format,
    required this.width,
    required this.height,
    required this.planes,
  });
  @override
  final ImageFormat format;
  @override
  final int width;
  @override
  final int height;
  @override
  final List<Plane> planes;
  @override
  double? get lensAperture => null;
  @override
  int? get sensorExposureTime => null;
  @override
  double? get sensorSensitivity => null;
}

CameraImage _widgetYuvFrame({int width = 8, int height = 8}) => _WidgetCameraImage(
      format: _WidgetImageFormat(ImageFormatGroup.yuv420),
      width: width,
      height: height,
      planes: [
        _WidgetPlane(Uint8List(width * height), width),
        _WidgetPlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
        _WidgetPlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
      ],
    );

CameraImage _neutralDarkWidgetYuvFrame({int width = 8, int height = 8}) {
  final uvLen = (width ~/ 2) * (height ~/ 2);
  return _WidgetCameraImage(
    format: _WidgetImageFormat(ImageFormatGroup.yuv420),
    width: width,
    height: height,
    planes: [
      _WidgetPlane(Uint8List(width * height), width),
      _WidgetPlane(Uint8List.fromList(List<int>.filled(uvLen, 128)), width ~/ 2),
      _WidgetPlane(Uint8List.fromList(List<int>.filled(uvLen, 128)), width ~/ 2),
    ],
  );
}

class _WidgetFakeTextOcrService implements TextOcrService {
  @override
  Future<void> initialize() async {}

  @override
  Future<TextOcrResult?> recognizeFile(String imagePath) async =>
      const TextOcrResult(
        text: 'Chapter One\nAccessible technology.',
        blocks: ['Chapter One', 'Accessible technology.'],
        inferenceMs: 25,
      );

  @override
  Future<TextOcrResult?> recognizeYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async =>
      const TextOcrResult(
        text: 'Chapter One\nAccessible technology.',
        blocks: ['Chapter One', 'Accessible technology.'],
        inferenceMs: 20,
      );

  @override
  Future<void> dispose() async {}
}
