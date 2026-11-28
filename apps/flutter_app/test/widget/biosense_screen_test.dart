import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/biosense/data/audio_capture.dart';
import 'package:neurosense_x/features/biosense/data/biosense_vision_service.dart';
import 'package:neurosense_x/features/biosense/domain/audio_events.dart';
import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_controller.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_screen.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/shared/widgets/confidence_meter.dart';
import 'package:neurosense_x/shared/widgets/state_view.dart';
import 'package:neurosense_x/shared/widgets/status_pill.dart';

class _FakeCapture implements AudioCapture {
  _FakeCapture(this.stopPath);

  final String stopPath;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> startWav({
    required String path,
    required int sampleRate,
    required int channels,
  }) async {}

  @override
  Future<String?> stop() async => stopPath;

  @override
  Future<void> dispose() async {}
}

class _FakeCameraSession implements BioSenseCameraSession {
  @override
  CameraController? get controller => null;

  @override
  CameraDescription get description => const CameraDescription(
        name: 'fake-back',
        lensDirection: CameraLensDirection.back,
        sensorOrientation: 0,
      );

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
  Future<String> takePicture() async => '/tmp/unused.jpg';

  @override
  Future<void> dispose() async {}
}

class _FakeLiveDetector implements BioSenseLiveDetector {
  final _results = StreamController<DetectionResult>.broadcast();

  @override
  Stream<DetectionResult> get results => _results.stream;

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
      const DetectionResult(objects: [], imageWidth: 640, imageHeight: 480);

  @override
  Future<void> dispose() async {
    await _results.close();
  }
}

MlpEngine _uncertainEngine() {
  return MlpEngine(
    parseManifest({
      'format_version': 1,
      'model_version': 'biosense-test',
      'name': 'biosense-test',
      'input': {
        'name': 'mfcc',
        'size': 26,
        'normalization': {
          'mean': List<double>.filled(26, 0.0),
          'std': List<double>.filled(26, 1.0),
        },
      },
      'layers': [
        {
          'type': 'dense',
          'units': 3,
          'activation': 'softmax',
          'weights': List<List<double>>.generate(26, (_) => [0.0, 0.0, 0.0]),
          'biases': [0.0, 0.0, 0.0], // uniform 33.3% < 50% threshold
        },
      ],
      'output': {
        'activation': 'softmax',
        'labels': ['cat', 'dog', 'rooster'],
      },
      'metrics': {},
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppVoice.resetForTest();
  });

  tearDown(() {
    AppVoice.resetForTest();
  });

  testWidgets('displays all 10 supported ESC-50 classes and real 43.37% baseline limitations',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BioSenseScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      for (final cls in const [
        'cat',
        'cow',
        'crow',
        'dog',
        'frog',
        'hen',
        'insects',
        'pig',
        'rooster',
        'sheep',
      ]) {
        expect(find.text(cls), findsOneWidget);
      }

      expect(find.textContaining('43.37%'), findsOneWidget);
      expect(find.textContaining('0.4300'), findsOneWidget);
      expect(find.textContaining('83 test clips'), findsOneWidget);
      expect(find.textContaining('CC BY-NC 3.0'), findsOneWidget);
      expect(find.textContaining('ESC-50 studio clips'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('uncertain prediction displays ConfidenceMeter and Below 50% threshold StatusPill',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final temp = Directory.systemTemp.createTempSync('biosense-widget-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final wavPath = '${temp.path}/clip.wav';
      File('test/fixtures/test_audio.wav').copySync(wavPath);

      final controller = BioSenseController(
        capture: _FakeCapture(wavPath),
        microphonePermission: () async => true,
        temporaryPath: () async => temp.path,
        engine: _uncertainEngine(),
      );
      await controller.start();
      await tester.runAsync(() => controller.stopAndAnalyze());

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BioSenseScreen(controller: controller)),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Uncertain — no class reported'), findsOneWidget);
      expect(find.widgetWithText(StatusPill, 'Below 50% threshold'), findsOneWidget);
      final meter = tester.widget<ConfidenceMeter>(find.byType(ConfidenceMeter));
      expect(meter.uncertain, isTrue);

      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('permission denial renders PermissionState with system settings action',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = BioSenseController(
        capture: _FakeCapture('/tmp/unused.wav'),
        microphonePermission: () async => false,
      );
      await controller.start();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: BioSenseScreen(controller: controller)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PermissionState), findsOneWidget);
      expect(find.text('Microphone permission needed'), findsOneWidget);
      expect(find.text('Open system settings'), findsOneWidget);

      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('4-mode switching updates UI controls cleanly', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = BioSenseController(
        capture: _FakeCapture('/tmp/unused.wav'),
        cameraSessionFactory: () async => _FakeCameraSession(),
        liveDetector: _FakeLiveDetector(),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(dark: true),
            home: Scaffold(body: BioSenseScreen(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.mode, BioSenseOperatingMode.audioScan);
      expect(find.text('Audio analysis & voice activity'), findsOneWidget);

      await tester.tap(find.text('Live Vision'));
      await tester.pumpAndSettle();
      expect(controller.mode, BioSenseOperatingMode.liveVision);
      expect(find.text('Live perception'), findsOneWidget);
      expect(find.text('Live entity counts'), findsOneWidget);

      await tester.tap(find.text('Multimodal'));
      await tester.pumpAndSettle();
      expect(controller.mode, BioSenseOperatingMode.multimodal);
      expect(find.text('Scan audio window'), findsOneWidget);
      expect(find.text('Audio analysis & voice activity'), findsOneWidget);

      await tester.tap(find.text('Snapshot'));
      await tester.pumpAndSettle();
      expect(controller.mode, BioSenseOperatingMode.snapshot);
      expect(find.text('Snapshot preview'), findsOneWidget);
      expect(find.text('Capture snapshot'), findsOneWidget);

      controller.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('counting dashboard, expandable entity cards, bounding-box & voice toggles work',
      (tester) async {
    final controller = BioSenseController(
      initialMode: BioSenseOperatingMode.liveVision,
      cameraSessionFactory: () async => _FakeCameraSession(),
      liveDetector: _FakeLiveDetector(),
    );
    await controller.start();

    const frame = DetectionResult(
      objects: [
        DetectedObject(label: 'person', score: 0.92, left: 40, top: 40, right: 160, bottom: 320),
        DetectedObject(label: 'dog', score: 0.85, left: 320, top: 200, right: 440, bottom: 360),
      ],
      imageWidth: 640,
      imageHeight: 480,
    );
    controller.processDetectionResultForTest(frame);
    controller.processDetectionResultForTest(frame);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: Scaffold(body: BioSenseScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('biosense_overlay_painter')), findsOneWidget);
    expect(find.text('Dog: 1'), findsOneWidget);
    expect(find.text('Person #1'), findsOneWidget);
    expect(find.text('Dog #1'), findsOneWidget);

    // Expand Person #1 card to inspect uncertainty & posture details.
    await tester.ensureVisible(find.text('Person #1'));
    await tester.tap(find.text('Person #1'));
    await tester.pumpAndSettle();
    expect(find.text('Posture: Unavailable'), findsOneWidget);
    expect(find.textContaining('camera motion is not separated'), findsWidgets);

    // Toggle bounding boxes off.
    final bboxToggle = find.widgetWithText(SwitchListTile, 'Bounding boxes');
    await tester.ensureVisible(bboxToggle);
    await tester.tap(bboxToggle);
    await tester.pumpAndSettle();
    expect(controller.showBoundingBoxes, isFalse);
    expect(find.byKey(const ValueKey('biosense_overlay_painter')), findsNothing);

    // Toggle auto-announce voice feedback on and verify interval chips.
    final voiceToggle = find.widgetWithText(SwitchListTile, 'Auto-announce environment');
    await tester.ensureVisible(voiceToggle);
    await tester.tap(voiceToggle);
    await tester.pumpAndSettle();
    expect(controller.autoAnnounceEnabled, isTrue);
    expect(find.text('2s'), findsOneWidget);
    expect(find.text('4s'), findsOneWidget);
    expect(find.text('8s'), findsOneWidget);

    await tester.tap(find.text('8s'));
    await tester.pumpAndSettle();
    expect(controller.announcementCooldown, const Duration(seconds: 8));

    controller.dispose();
  });

  testWidgets('environment summary Copy and Save observation preview sheet persist to VisualMemory',
      (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copiedText = args['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final controller = BioSenseController(
      initialMode: BioSenseOperatingMode.liveVision,
      cameraSessionFactory: () async => _FakeCameraSession(),
      liveDetector: _FakeLiveDetector(),
    );
    await controller.start();

    const frame = DetectionResult(
      objects: [
        DetectedObject(label: 'person', score: 0.90, left: 260, top: 80, right: 380, bottom: 380),
      ],
      imageWidth: 640,
      imageHeight: 480,
    );
    controller.processDetectionResultForTest(frame);
    controller.processDetectionResultForTest(frame);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: Scaffold(body: BioSenseScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Copy summary.
    final copyBtn = find.text('Copy summary');
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copiedText, contains('One person is visible'));

    // Open Save observation preview sheet and save with edited notes.
    final saveBtn = find.text('Save observation');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(find.text('Save observation to VisualMemory'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes (editable summary)'),
      'Confirmed person near center doorway',
    );
    await tester.pump();
    await tester.tap(find.text('Confirm & save'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final saved = await PreferencesObservationStore(prefs).load();
    expect(saved.length, 1);
    expect(saved.single.sourceModule, 'biosense');
    expect(saved.single.provenance, 'user_confirmed');
    expect(saved.single.note, 'Confirmed person near center doorway');

    controller.dispose();
  });

  testWidgets('opens Supported classes and Model info sheets', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: BioSenseScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Supported classes'));
    await tester.pumpAndSettle();
    expect(find.text('Supported BioSense classes'), findsOneWidget);
    expect(find.text('Visual classes (EfficientDet-Lite0 COCO)'), findsOneWidget);
    await tester.ensureVisible(find.text('Close'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Model info'));
    await tester.pumpAndSettle();
    expect(find.text('BioSense model information'), findsOneWidget);
    expect(find.text('Vision detector'), findsOneWidget);
    expect(find.textContaining('YAMNet (AudioSet 521-class)'), findsOneWidget);
    await tester.ensureVisible(find.text('Close'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('renders without layout overflow at 2.0x text scaling across modes',
      (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = BioSenseController(
      initialMode: BioSenseOperatingMode.multimodal,
      cameraSessionFactory: () async => _FakeCameraSession(),
      liveDetector: _FakeLiveDetector(),
    );
    await controller.start();

    const frame = DetectionResult(
      objects: [
        DetectedObject(label: 'person', score: 0.90, left: 60, top: 50, right: 160, bottom: 260),
        DetectedObject(label: 'dog', score: 0.85, left: 320, top: 200, right: 440, bottom: 350),
      ],
      imageWidth: 640,
      imageHeight: 480,
    );
    controller.processDetectionResultForTest(frame);
    controller.processDetectionResultForTest(frame);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.0),
            ),
            child: child!,
          ),
          home: Scaffold(body: BioSenseScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Audio Scan'));
    await tester.tap(find.text('Audio Scan'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    controller.dispose();
  });

  testWidgets('Deaf Sound Radar triggers urgent visual alert banner on Smoke alarm and dismisses cleanly',
      (tester) async {
    final controller = BioSenseController(
      capture: _FakeCapture('/tmp/unused.wav'),
      cameraSessionFactory: () async => _FakeCameraSession(),
      liveDetector: _FakeLiveDetector(),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: Scaffold(body: BioSenseScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Deaf Sound Radar'), findsOneWidget);
    expect(find.text('Start Sound Radar'), findsOneWidget);

    controller.processRadarClassificationForTest(
      AudioClassificationResult(
        modelVersion: 'yamnet-audioset-tflite',
        datasetSource: 'AudioSet',
        reportedModelAccuracy: 0.0,
        reportedMacroF1: 0.0,
        predictions: const [
          AudioClassScore(label: 'Smoke alarm', confidence: 0.88),
        ],
        topPrediction: const AudioClassScore(label: 'Smoke alarm', confidence: 0.88),
        isMultiLabel: true,
        isUncertain: false,
        timestamp: DateTime(2026, 11, 28, 11, 0, 0),
      ),
    );
    await tester.pump();

    expect(find.text('FIRE / SMOKE ALARM DETECTED'), findsOneWidget);
    expect(find.text('Dismiss alert'), findsOneWidget);

    await tester.tap(find.text('Dismiss alert'));
    await tester.pump();

    expect(find.text('FIRE / SMOKE ALARM DETECTED'), findsNothing);
    expect(controller.activeRadarAlert, isNull);
    expect(controller.radarAlertsHistory, hasLength(1));

    controller.dispose();
  });
}
