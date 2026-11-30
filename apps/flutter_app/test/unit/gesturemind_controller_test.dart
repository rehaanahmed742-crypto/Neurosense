import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/gesturemind/data/cloud_isl_service.dart';
import 'package:neurosense_x/features/gesturemind/data/continuous_translation_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_inference_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart';
import 'package:neurosense_x/features/gesturemind/domain/continuous_sign_segmenter.dart';
import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_landmark_buffer.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_controller.dart';
import 'package:neurosense_x/features/gesturemind/presentation/preview_transform.dart';

class FakeCameraSession implements GestureCameraSession {
  FakeCameraSession(this._description);

  final CameraDescription _description;
  Completer<void>? initCompleter;
  bool initialized = false;
  bool streaming = false;
  bool disposed = false;
  void Function(CameraImage image)? frameCallback;

  @override
  CameraController? get controller => null;

  @override
  CameraDescription get description => _description;

  @override
  DeviceOrientation get deviceOrientation => DeviceOrientation.portraitUp;

  @override
  bool get isStreamingImages => streaming;

  @override
  Future<void> initialize() async {
    if (initCompleter != null) {
      await initCompleter!.future;
    }
    initialized = true;
  }

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) async {
    streaming = true;
    frameCallback = onAvailable;
  }

  @override
  Future<void> stopImageStream() async {
    streaming = false;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    streaming = false;
  }
}

class FakePoseLandmarkerSession implements PoseLandmarkerSession {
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

class FakeHandLandmarkerSession implements HandLandmarkerSession {
  final StreamController<HandLandmarkerResult> controller =
      StreamController<HandLandmarkerResult>.broadcast();
  bool disposed = false;
  final List<int> detectedTimestamps = [];

  @override
  Stream<HandLandmarkerResult> get results => controller.stream;

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {
    detectedTimestamps.add(timestampMilliseconds);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await controller.close();
  }
}

class _FakeImageFormat implements ImageFormat {
  _FakeImageFormat(this.group);

  @override
  final ImageFormatGroup group;

  @override
  dynamic get raw => null;
}

class _FakePlane implements Plane {
  _FakePlane(this.bytes, this.bytesPerRow);

  @override
  final Uint8List bytes;

  @override
  int? get bytesPerPixel => 1;

  @override
  final int bytesPerRow;

  @override
  int? get height => null;

  @override
  int? get width => null;
}

class _FakeCameraImage implements CameraImage {
  _FakeCameraImage({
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

CameraImage validYuvCameraImage({int width = 4, int height = 4}) {
  return _FakeCameraImage(
    format: _FakeImageFormat(ImageFormatGroup.yuv420),
    width: width,
    height: height,
    planes: [
      _FakePlane(Uint8List(width * height), width),
      _FakePlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
      _FakePlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
    ],
  );
}

List<NormalizedLandmark> uprightHand({double dyPerJoint = -0.02}) {
  return [
    for (var i = 0; i < 21; i++)
      NormalizedLandmark(
        x: 0.5,
        y: (0.8 + i * dyPerJoint).clamp(0.0, 1.0),
        z: 0.0,
      ),
  ];
}

/// Engine that scores:
/// - index 0 ('palm'): upright vertical hand (dy < 0, x ~ 0.5)
/// - index 1 ('two_up'): high x (x > 0.7)
/// - index 2 ('no_gesture'): low upright y (y > 0.7)
/// - index 3 ('fist'): negative x or rotated-only fallback
MlpEngine orientationSensitiveEngine() {
  // Feature 0 is x0, feature 1 is y0, feature 16 is x8, feature 17 is y8 (index tip).
  final weights = List<List<double>>.generate(42, (_) => [0.0, 0.0, 0.0, 0.0]);
  // If index tip y8 < wrist y0 (upright hand): y0 - y8 > 0 -> boost 'palm'.
  weights[1][0] = 20.0;
  weights[17][0] = -20.0;
  // Sideways sensor orientation (x0 - x8 > 0) would falsely boost 'fist' if unrotated!
  weights[0][3] = 20.0;
  weights[16][3] = -20.0;
  // High x0 boosts 'two_up' when x0 > 0.8
  weights[0][1] = 10.0;
  // Low y8 > 0.85 boosts 'no_gesture'
  weights[17][2] = 10.0;

  return MlpEngine(
    parseManifest({
      'format_version': 1,
      'model_version': 'test-42',
      'name': 'gesture-test',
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
          'units': 4,
          'activation': 'softmax',
          'weights': weights,
          'biases': [0.0, -10.0, -10.0, -1.0],
        },
      ],
      'output': {
        'activation': 'softmax',
        'labels': ['palm', 'two_up', 'no_gesture', 'fist'],
      },
      'metrics': {},
    }),
  );
}

HandLandmarkerResult makeResult(
  List<List<NormalizedLandmark>> hands, {
  int? timestampMilliseconds,
}) {
  return HandLandmarkerResult(
    handedness: [for (final _ in hands) const <MediaPipeCategory>[]],
    handLandmarks: hands,
    handWorldLandmarks: [for (final _ in hands) const <Landmark>[]],
    imageWidth: 640,
    imageHeight: 480,
    timestampMilliseconds: timestampMilliseconds,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frontCamera = CameraDescription(
    name: 'front',
    lensDirection: CameraLensDirection.front,
    sensorOrientation: 270,
  );
  const backCamera = CameraDescription(
    name: 'back',
    lensDirection: CameraLensDirection.back,
    sensorOrientation: 90,
  );

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppFeedback.enabled = false;
    AppVoice.resetForTest();
  });

  tearDown(() {
    AppVoice.resetForTest();
    debugDefaultTargetPlatformOverride = null;
  });

  test('cancelling mid-init via stop() releases camera and landmarker cleanly', () async {
    final camera = FakeCameraSession(frontCamera)..initCompleter = Completer<void>();
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    final startFuture = controller.start();
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, GestureMindStatus.starting);

    await controller.stop();
    expect(controller.status, GestureMindStatus.idle);

    camera.initCompleter!.complete();
    await startFuture;

    expect(controller.status, GestureMindStatus.idle);
    expect(camera.disposed, isTrue);
    expect(landmarker.disposed, isTrue);
    controller.dispose();
  });

  test('disposing mid-init does not notify listeners after dispose and frees resources', () async {
    final camera = FakeCameraSession(frontCamera)..initCompleter = Completer<void>();
    final landmarker = FakeHandLandmarkerSession();
    var notifications = 0;
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );
    controller.addListener(() => notifications++);

    final startFuture = controller.start();
    await Future<void>.delayed(Duration.zero);
    final beforeDispose = notifications;

    controller.dispose();
    camera.initCompleter!.complete();
    await startFuture;

    expect(notifications, beforeDispose);
    expect(camera.disposed, isTrue);
    expect(landmarker.disposed, isTrue);
  });

  test('rotated sensor-space landmarks align upright by frame timestamp metadata', () async {
    final camera = FakeCameraSession(backCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [backCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    expect(controller.status, GestureMindStatus.running);

    // Back camera portraitUp has sensorOrientation=90 -> uprightRotationDegrees = 90.
    controller.processFrameForTest(validYuvCameraImage());
    final ts = landmarker.detectedTimestamps.single;

    // Build an upright palm, then invert the 90-degree rotation so the landmark
    // coordinates are in unrotated sensor space (wrist at right, tip at left).
    final upright = uprightHand(dyPerJoint: -0.02);
    final sensorHand = [
      for (final lm in upright)
        // Inverse of 90 CW (1 - y, x) is (y, 1 - x):
        NormalizedLandmark(x: lm.y, y: 1 - lm.x, z: 0.0),
    ];

    // Confirm raw unrotated sensorHand would have misclassified as 'fist'.
    final rawEngine = orientationSensitiveEngine();
    final unrotatedFeatures = [
      for (final lm in sensorHand) ...[lm.x, lm.y],
    ];
    expect(rawEngine.classify(unrotatedFeatures, threshold: 0.5).label, 'fist');

    // Controller uses per-frame rotation=90 from timestamp metadata and classifies as 'palm'.
    controller.processResultForTest(makeResult([sensorHand], timestampMilliseconds: ts));
    await Future<void>.delayed(Duration.zero);
    expect(controller.prediction?.unknown, isFalse);
    expect(controller.prediction?.label, 'palm');

    // Verify rotateNormalizedPoint round-trip for 90 deg.
    final (rx, ry) = rotateNormalizedPoint(sensorHand.first.x, sensorHand.first.y, 90);
    expect(rx, closeTo(upright.first.x, 1e-9));
    expect(ry, closeTo(upright.first.y, 1e-9));

    controller.dispose();
  });

  test('stale async classification does not overwrite cleared state on empty or two-hand frames', () async {
    final asyncEngineCompleter = Completer<MlpEngine>();
    var loadCount = 0;
    final camera = FakeCameraSession(backCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engineLoader: () {
        loadCount++;
        if (loadCount == 1) return Future.value(orientationSensitiveEngine());
        return asyncEngineCompleter.future;
      },
      cameraPermission: () async => true,
      cameraEnumerator: () async => [backCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    expect(controller.status, GestureMindStatus.running);

    // Force a pending async _engineCache lookup for the next frame result.
    controller.resetEngineCacheForTest();
    controller.processResultForTest(makeResult([uprightHand()]));
    expect(controller.prediction, isNull);

    // Before the async engine completes, an empty frame clears the hand state.
    controller.processResultForTest(makeResult(const []));
    expect(controller.prediction, isNull);
    expect(controller.overlayLandmarks, isNull);

    // Completing the older frame's engine load must NOT resurrect prediction.
    asyncEngineCompleter.complete(orientationSensitiveEngine());
    await Future<void>.delayed(Duration.zero);
    expect(controller.prediction, isNull);

    // Two-hand frame increments rejectedTwoHands and keeps prediction null.
    controller.processResultForTest(makeResult([uprightHand(), uprightHand()]));
    expect(controller.rejectedTwoHands, 1);
    expect(controller.prediction, isNull);
    expect(controller.overlayLandmarks, isNull);

    // Hand with != 21 landmarks never populates overlayLandmarks.
    controller.processResultForTest(makeResult([uprightHand().sublist(0, 10)]));
    expect(controller.overlayLandmarks, isNull);
    expect(controller.rejectedFrames, 1);

    controller.dispose();
  });

  test('TTS deduplicates repeated labels within cooldown and suppresses no_gesture/unknown', () async {
    var now = DateTime(2026, 11, 27, 10, 0, 0);
    final spoken = <String>[];
    AppVoice.enabled = true;
    AppVoice.clock = () => now;
    AppVoice.speakerOverride = (text) async => spoken.add(text);

    // Build an engine whose weights directly pick label by x0 value.
    final weights = List<List<double>>.generate(42, (_) => [0.0, 0.0, 0.0]);
    weights[0] = [10.0, -10.0, 0.0]; // x0 large -> two_up; x0 small -> palm
    weights[1] = [0.0, 0.0, 20.0]; // y0 large -> no_gesture
    final ttsEngine = MlpEngine(
      parseManifest({
        'format_version': 1,
        'model_version': 'tts-test',
        'name': 'tts-test',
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
            'units': 3,
            'activation': 'softmax',
            'weights': weights,
            'biases': [0.0, 5.0, -8.0],
          },
        ],
        'output': {
          'activation': 'softmax',
          'labels': ['two_up', 'palm', 'no_gesture'],
        },
        'metrics': {},
      }),
    );

    const uprightCamera = CameraDescription(
      name: 'upright',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 0,
    );
    final controller = GestureMindController(
      engine: ttsEngine,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [uprightCamera],
      cameraFactory: (_) => FakeCameraSession(uprightCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
      clock: () => now,
      confidenceThreshold: 0.6,
    );
    await controller.start();

    List<NormalizedLandmark> handWith(double x0, double y0) => [
          NormalizedLandmark(x: x0, y: y0, z: 0.0),
          for (var i = 1; i < 21; i++) const NormalizedLandmark(x: 0.5, y: 0.3, z: 0.0),
        ];

    // 1. First 'palm' speaks once.
    controller.processResultForTest(makeResult([handWith(0.0, 0.1)]));
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['Gesture palm']);

    // 2. Repeated 'palm' within 1500ms is deduplicated.
    now = now.add(const Duration(milliseconds: 500));
    controller.processResultForTest(makeResult([handWith(0.0, 0.1)]));
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['Gesture palm']);

    // 3. 'no_gesture' marks prediction.unknown=true and is NEVER spoken.
    now = now.add(const Duration(milliseconds: 500));
    controller.processResultForTest(makeResult([handWith(0.5, 1.0)]));
    await Future<void>.delayed(Duration.zero);
    expect(controller.prediction?.unknown, isTrue);
    expect(controller.prediction?.isNegativeClass, isTrue);
    expect(spoken, ['Gesture palm']);

    // 4. Distinct label 'two_up' formats underscore as space and speaks immediately.
    controller.processResultForTest(makeResult([handWith(1.0, 0.0)]));
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['Gesture palm', 'Gesture two up']);

    // 5. Same label 'two_up' after >= 1500ms cooldown can speak again.
    now = now.add(const Duration(milliseconds: 1600));
    controller.processResultForTest(makeResult([handWith(1.0, 0.0)]));
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['Gesture palm', 'Gesture two up', 'Gesture two up']);

    // 6. cycleConfidenceThreshold synchronously re-evaluates prediction.
    final beforeThreshold = controller.confidenceThreshold;
    controller.cycleConfidenceThreshold();
    expect(controller.confidenceThreshold, isNot(beforeThreshold));
    expect(controller.prediction?.threshold, controller.confidenceThreshold);

    controller.dispose();
  });

  test('_onResultError preserves error status and errorMessage while releasing resources', () async {
    final camera = FakeCameraSession(frontCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    expect(controller.status, GestureMindStatus.running);

    landmarker.controller.addError(StateError('native crash'));
    await Future<void>.delayed(Duration.zero);

    expect(controller.status, GestureMindStatus.error);
    expect(controller.errorCode, 'detector');
    expect(controller.errorMessage, contains('Hand detection failed'));
    expect(camera.disposed, isTrue);
    expect(landmarker.disposed, isTrue);

    controller.dispose();
  });

  test('engine load failure during start transitions to error state', () async {
    final camera = FakeCameraSession(frontCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engineLoader: () async => throw const ManifestFormatException('corrupt manifest'),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    expect(controller.status, GestureMindStatus.error);
    expect(controller.errorCode, 'model');
    expect(camera.disposed, isTrue);
    expect(landmarker.disposed, isTrue);
    controller.dispose();
  });

  test('invalid camera frame increments rejectedFrames without crashing stream', () async {
    final camera = FakeCameraSession(frontCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    final badImage = _FakeCameraImage(
      format: _FakeImageFormat(ImageFormatGroup.jpeg),
      width: 4,
      height: 4,
      planes: const [],
    );
    controller.processFrameForTest(badImage);

    expect(controller.rejectedFrames, 1);
    expect(controller.status, GestureMindStatus.running);
    controller.dispose();
  });

  test('ISL mode stays unavailable without model and never substitutes HaGRIDv2', () async {
    final camera = FakeCameraSession(frontCamera);
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      islService: IslInferenceService(assetLoader: (_) async => null),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => camera,
      landmarkerFactory: () async => landmarker,
    );

    await controller.start();
    await controller.setMode(GestureRecognitionMode.isl);
    expect(controller.mode, GestureRecognitionMode.isl);
    expect(controller.islModelAvailable, isFalse);

    // Emit 2-hand landmarks: overlays update, temporal buffer fills, prediction stays null.
    controller.processResultForTest(
      HandLandmarkerResult(
        handedness: const [
          [MediaPipeCategory(score: 0.95, index: 0, categoryName: 'Left')],
          [MediaPipeCategory(score: 0.95, index: 1, categoryName: 'Right')],
        ],
        handLandmarks: [uprightHand(), uprightHand()],
        handWorldLandmarks: const [[], []],
        imageWidth: 640,
        imageHeight: 480,
      ),
    );
    expect(controller.handCount, 2);
    expect(controller.overlayHands.length, 2);
    expect(controller.temporalBufferedFrames, 1);
    expect(controller.prediction, isNull);

    // Switching back to generic cancels ISL state cleanly.
    await controller.setMode(GestureRecognitionMode.genericGestures);
    expect(controller.temporalBufferedFrames, 0);
    expect(controller.overlayHands, isEmpty);
    controller.dispose();
  });

  test('ISL stabilization, candidate confirmation, and text composition undo/edit work', () async {
    final islEngine = MlpEngine(
      parseManifest({
        'format_version': 1,
        'model_version': 'isl-test-v1',
        'name': 'isl-test',
        'input': {
          'name': 'bimanual',
          'size': BimanualFeatureExtractor.featureDim,
          'normalization': {
            'mean': List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0),
            'std': List<double>.filled(BimanualFeatureExtractor.featureDim, 1.0),
          },
        },
        'layers': [
          {
            'type': 'dense',
            'units': 2,
            'activation': 'softmax',
            'weights': List.generate(
              BimanualFeatureExtractor.featureDim,
              (_) => [0.0, 0.0],
            ),
            'biases': [6.0, -6.0],
          },
        ],
        'output': {
          'activation': 'softmax',
          'labels': ['HELP', 'no_sign'],
        },
        'metrics': {},
      }),
    );

    final controller = GestureMindController(
      islService: IslInferenceService(engine: islEngine),
      initialMode: GestureRecognitionMode.isl,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
    );
    await controller.start();

    final result = HandLandmarkerResult(
      handedness: const [
        [MediaPipeCategory(score: 0.9, index: 0, categoryName: 'Right')],
      ],
      handLandmarks: [uprightHand()],
      handWorldLandmarks: const [[]],
      imageWidth: 640,
      imageHeight: 480,
    );

    // Stabilizer requires 3 frames of consensus.
    controller.processResultForTest(result);
    controller.processResultForTest(result);
    expect(controller.pendingCandidate, isNull);
    controller.processResultForTest(result);
    expect(controller.pendingCandidate, 'HELP');

    controller.confirmCandidateSign();
    expect(controller.composedText, 'HELP');
    controller.appendComposedToken('A');
    controller.appendComposedToken('B');
    expect(controller.composedText, 'HELP AB');
    controller.insertSpace();
    controller.appendComposedToken('C');
    expect(controller.composedText, 'HELP AB C');

    controller.backspace();
    expect(controller.composedText, 'HELP AB ');
    controller.backspace();
    expect(controller.composedText, 'HELP AB');
    controller.undoComposition();
    expect(controller.composedText, 'HELP AB ');
    controller.clearComposition();
    expect(controller.composedText, isEmpty);

    // Direct text editing preserves undo stack.
    controller.setComposedText('THANK YOU');
    expect(controller.composedText, 'THANK YOU');
    controller.undoComposition();
    expect(controller.composedText, isEmpty);
    controller.dispose();
  });

  test('bounded scheduler drops busy frames, rejects stale results, and reuses cached engine across stop/start', () async {
    var now = DateTime(2026, 11, 28, 12, 0, 0);
    var engineLoads = 0;
    final landmarker = FakeHandLandmarkerSession();
    final controller = GestureMindController(
      engineLoader: () async {
        engineLoads++;
        return orientationSensitiveEngine();
      },
      cameraPermission: () async => true,
      cameraEnumerator: () async => [backCamera],
      cameraFactory: (_) => FakeCameraSession(backCamera),
      landmarkerFactory: () async => landmarker,
      clock: () => now,
    );

    await controller.start();
    expect(engineLoads, 1);

    // First frame dispatches; subsequent rapid frames while in-flight are dropped without conversion.
    controller.processFrameForTest(validYuvCameraImage());
    now = now.add(const Duration(milliseconds: 16));
    controller.processFrameForTest(validYuvCameraImage());
    now = now.add(const Duration(milliseconds: 16));
    controller.processFrameForTest(validYuvCameraImage());

    expect(landmarker.detectedTimestamps.length, 1);
    expect(controller.performanceSnapshot.framesDispatched, 1);
    expect(controller.performanceSnapshot.framesDroppedBusy, 2);

    // Complete frame 1.
    final ts1 = landmarker.detectedTimestamps.single;
    now = now.add(const Duration(milliseconds: 40));
    controller.processResultForTest(makeResult([uprightHand()], timestampMilliseconds: ts1));
    expect(controller.prediction?.label, 'palm');

    // Out-of-order result with older timestamp is rejected and does not overwrite state.
    controller.processResultForTest(
      makeResult(const [], timestampMilliseconds: ts1 - 1),
    );
    expect(controller.prediction?.label, 'palm');
    expect(controller.performanceSnapshot.framesDroppedStale, 1);

    // Stop and restart reuses the cached HaGRIDv2 engine without reloading.
    await controller.stop();
    await controller.start();
    expect(engineLoads, 1);
    controller.dispose();
  });

  test('preview fit mode, framing guide, and targeted ValueNotifiers update cleanly', () async {
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
    );
    await controller.start();

    var overlayUpdates = 0;
    var predictionUpdates = 0;
    controller.overlayListenable.addListener(() => overlayUpdates++);
    controller.predictionListenable.addListener(() => predictionUpdates++);

    controller.togglePreviewFitMode();
    expect(controller.previewFitMode, PreviewFitMode.cover);
    controller.toggleFramingGuide();
    expect(controller.showFramingGuide, isTrue);

    controller.processResultForTest(makeResult([uprightHand()]));
    expect(overlayUpdates, greaterThanOrEqualTo(3));
    expect(predictionUpdates, greaterThanOrEqualTo(1));
    expect(controller.overlayListenable.value.handCount, 1);
    expect(controller.predictionListenable.value.prediction, isNotNull);

    controller.dispose();
  });

  test('rapid ISL task switching during async load still loads the final selected model', () async {
    final protoCompleter = Completer<String?>();
    var protoLoads = 0;
    var temporalLoads = 0;
    final temporalJson = jsonEncode({
      'format_version': 1,
      'model_version': 'isl-temporal-test-v1',
      'name': 'isl-temporal-test',
      'input': {
        'name': 'seq',
        'size': TemporalLandmarkBuffer.defaultMaxFrames *
            BimanualFeatureExtractor.featureDim,
        'normalization': {
          'mean': List<double>.filled(
            TemporalLandmarkBuffer.defaultMaxFrames *
                BimanualFeatureExtractor.featureDim,
            0.0,
          ),
          'std': List<double>.filled(
            TemporalLandmarkBuffer.defaultMaxFrames *
                BimanualFeatureExtractor.featureDim,
            1.0,
          ),
        },
      },
      'layers': [
        {
          'type': 'dense',
          'units': 2,
          'activation': 'softmax',
          'weights': List.generate(
            TemporalLandmarkBuffer.defaultMaxFrames *
                BimanualFeatureExtractor.featureDim,
            (_) => [0.0, 0.0],
          ),
          'biases': [4.0, -4.0],
        },
      ],
      'output': {
        'activation': 'softmax',
        'labels': ['NAMASTE', 'no_sign'],
      },
      'metrics': {},
    });

    final islProto = IslPrototypeService(
      assetLoader: (_) {
        protoLoads++;
        return protoCompleter.future;
      },
    );
    final islTemporal = IslInferenceService(
      assetLoader: (_) async {
        temporalLoads++;
        return temporalJson;
      },
    );

    final controller = GestureMindController(
      islProtoService: islProto,
      islTemporalService: islTemporal,
      initialMode: GestureRecognitionMode.isl,
    );

    // Trigger prototype10k load (stalls on protoCompleter), then immediately
    // switch to isolatedWords while the first load is still in flight.
    final f1 = controller.setIslTaskMode(IslTaskMode.prototype10k);
    final f2 = controller.setIslTaskMode(IslTaskMode.isolatedWords);

    protoCompleter.complete(null);
    await Future.wait([f1, f2]);

    expect(protoLoads, 1);
    expect(temporalLoads, 1);
    expect(controller.islTaskMode, IslTaskMode.isolatedWords);
    expect(controller.activeSignModelAvailable, isTrue);
    expect(controller.islModelVersion, 'isl-temporal-test-v1');
    controller.dispose();
  });

  test('switchCamera resets session metrics, clears stale overlays, and updates mirror state', () async {
    final sessions = <FakeCameraSession>[];
    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera, backCamera],
      cameraFactory: (desc) {
        final s = FakeCameraSession(desc);
        sessions.add(s);
        return s;
      },
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
    );

    await controller.start();
    expect(controller.canSwitchCamera, isTrue);
    expect(controller.frameMirrored, isTrue);

    controller.processResultForTest(makeResult([uprightHand()]));
    expect(controller.prediction?.label, 'palm');
    expect(controller.overlayHands, isNotEmpty);

    await controller.switchCamera();
    expect(sessions.first.disposed, isTrue);
    expect(sessions.length, 2);
    expect(controller.prediction, isNull);
    expect(controller.overlayHands, isEmpty);
    expect(controller.frameMirrored, isFalse);

    controller.dispose();
  });

  test('generic TTS obeys 1.5s duplicate suppression and never auto-speaks in ISL mode', () async {
    var now = DateTime(2026, 11, 28, 12, 0, 0);
    final spoken = <String>[];
    AppVoice.enabled = true;
    AppVoice.audioDuckingEnabled = false;
    AppVoice.clock = () => now;
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};
    AppVoice.speakerOverride = (msg) async => spoken.add(msg);

    final controller = GestureMindController(
      engine: orientationSensitiveEngine(),
      cameraPermission: () async => true,
      cameraEnumerator: () async => [backCamera],
      cameraFactory: (_) => FakeCameraSession(backCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
      clock: () => now,
    );

    await controller.start();
    controller.processResultForTest(makeResult([uprightHand()]));
    expect(spoken, ['Gesture palm']);

    // Within 1.5s cooldown: duplicate suppressed.
    now = now.add(const Duration(milliseconds: 500));
    controller.processResultForTest(makeResult([uprightHand()]));
    expect(spoken, ['Gesture palm']);

    // After 1.5s cooldown: allowed again.
    now = now.add(const Duration(milliseconds: 1600));
    controller.processResultForTest(makeResult([uprightHand()]));
    expect(spoken, ['Gesture palm', 'Gesture palm']);

    // Switching to ISL never auto-speaks.
    await controller.setMode(GestureRecognitionMode.isl);
    controller.processResultForTest(makeResult([uprightHand()]));
    expect(spoken.length, 2);

    controller.dispose();
  });

  test('pendingCandidateRecord stays synchronized with label and clears on no-sign, stop, and switchCamera', () async {
    final weights = List<List<double>>.generate(93, (_) => [0.0, 0.0]);
    weights[0][0] = 0.0;
    final islEngine = MlpEngine(
      parseManifest({
        'format_version': 1,
        'model_version': 'isl-sync-test',
        'name': 'isl-sync',
        'input': {
          'name': 'bimanual',
          'size': 93,
          'normalization': {
            'mean': List<double>.filled(93, 0.0),
            'std': List<double>.filled(93, 1.0),
          },
        },
        'layers': [
          {
            'type': 'dense',
            'units': 2,
            'activation': 'softmax',
            'weights': weights,
            'biases': [4.0, -4.0],
          },
        ],
        'output': {
          'activation': 'softmax',
          'labels': ['THANK_YOU', 'WATER'],
        },
        'metrics': {},
      }),
    );

    final controller = GestureMindController(
      islService: IslInferenceService(engine: islEngine),
      initialMode: GestureRecognitionMode.isl,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera, backCamera],
      cameraFactory: (desc) => FakeCameraSession(desc),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
    );
    await controller.start();

    final handRes = HandLandmarkerResult(
      handedness: const [
        [MediaPipeCategory(score: 0.9, index: 0, categoryName: 'Right')],
      ],
      handLandmarks: [uprightHand()],
      handWorldLandmarks: const [[]],
      imageWidth: 640,
      imageHeight: 480,
    );

    // 3 identical frames stabilize THANK_YOU and create matching immutable SignCandidate.
    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    expect(controller.islStabilizedLabel, 'THANK_YOU');
    expect(controller.pendingCandidate, 'THANK_YOU');
    expect(controller.pendingCandidateRecord?.formattedLabel, 'THANK YOU');
    expect(
      controller.predictionListenable.value.pendingCandidateRecord?.label,
      'THANK_YOU',
    );

    // Empty hands drop consensus -> pendingCandidateRecord must clear too (never stale).
    controller.processResultForTest(makeResult(const []));
    controller.processResultForTest(makeResult(const []));
    controller.processResultForTest(makeResult(const []));
    expect(controller.islStabilizedLabel, isNull);
    expect(controller.pendingCandidateRecord, isNull);
    expect(controller.pendingCandidate, isNull);

    // Re-stabilize, then verify switchCamera() and stop() clear pendingCandidateRecord.
    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    expect(controller.pendingCandidateRecord?.label, 'THANK_YOU');

    await controller.switchCamera();
    expect(controller.pendingCandidateRecord, isNull);

    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    controller.processResultForTest(handRes);
    expect(controller.pendingCandidateRecord?.label, 'THANK_YOU');

    await controller.stop();
    expect(controller.pendingCandidateRecord, isNull);
    controller.dispose();
  });

  test('islConversation never falls back to A–Z and manages live subtitles, transcript undo/edit, TTS cooldown, and partner replies', () async {
    var now = DateTime(2026, 11, 28, 12, 0, 0);
    final spoken = <String>[];
    AppVoice.enabled = true;
    AppVoice.audioDuckingEnabled = false;
    AppVoice.clock = () => now;
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};
    AppVoice.speakerOverride = (msg) async => spoken.add(msg);

    // Unbundled continuous model must honestly stay unavailable even when hand frames arrive.
    final unbundledController = GestureMindController(
      continuousTranslationService: ContinuousIslTranslationService(
        assetLoader: (_) async => null,
      ),
      initialMode: GestureRecognitionMode.islConversation,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
      clock: () => now,
    );
    unbundledController.setIslEngine(GestureIslEngine.offline);
    await unbundledController.start();
    expect(unbundledController.liveSubtitle.status, SubtitleStatus.unavailable);
    unbundledController.processResultForTest(makeResult([uprightHand()]));
    expect(unbundledController.liveSubtitle.status, SubtitleStatus.unavailable);
    expect(unbundledController.liveSubtitle.englishText, isEmpty);
    unbundledController.dispose();

    // Mock backend tests continuous partial -> finalized -> transcript -> edit/undo -> speak cooldown -> partner reply.
    final controller = GestureMindController(
      continuousTranslationService: ContinuousIslTranslationService(
        backend: _TestContinuousBackend(),
      ),
      initialMode: GestureRecognitionMode.islConversation,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
      clock: () => now,
    );
    controller.setIslEngine(GestureIslEngine.offline);
    await controller.start();

    controller.processConversationInferenceForTest(
      hands: [
        HandObservation.fromMediaPipe(uprightHand(), 'Right'),
      ],
      timestampMs: 100,
      observedTokens: const ['NEED', 'WATER'],
    );
    expect(controller.liveSubtitle.status, SubtitleStatus.partial);
    expect(controller.liveSubtitle.englishText, 'I need water.');

    // P0: a model-finalized draft is NOT a confirmed transcript entry and is
    // never spoken automatically. Confirmation is an explicit signer action.
    controller.finishCurrentUtterance();
    expect(controller.liveSubtitle.status, SubtitleStatus.finalized);
    expect(controller.conversationTranscript, isEmpty);
    expect(await controller.speakCurrentOrConfirmedTranslation(), isFalse);
    expect(spoken, isEmpty);

    controller.editCurrentSubtitle('Please bring me water.');
    expect(controller.liveSubtitle.status, SubtitleStatus.userCorrected);
    expect(await controller.speakCurrentOrConfirmedTranslation(), isFalse);
    controller.confirmCurrentSubtitle(speak: true);
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['Please bring me water.']);
    final turnsAfterConfirm = controller.bridgeTurns.length;
    controller.confirmCurrentSubtitle();
    expect(controller.bridgeTurns.length, turnsAfterConfirm);
    expect(controller.conversationTranscript, hasLength(1));

    // Duplicate speak within cooldown is suppressed; after cooldown allowed.
    expect(await controller.speakCurrentOrConfirmedTranslation(), isFalse);
    now = now.add(const Duration(seconds: 2));
    expect(await controller.speakCurrentOrConfirmedTranslation(), isTrue);
    expect(spoken.length, 2);

    // Transcript editing, deletion & undo.
    final lastId = controller.conversationTranscript.last.id;
    controller.editTranscriptEntry(lastId, 'I need warm water.');
    expect(controller.conversationTranscript.last.englishText, 'I need warm water.');
    expect(controller.canUndoTranscript, isTrue);
    controller.undoLastTranscriptEntry();
    expect(controller.conversationTranscript.last.englishText, 'Please bring me water.');

    // Two-way partner typed reply + edit + delete.
    controller.addTypedPartnerReply('Sure, bringing water right now.');
    expect(controller.bridgeTurns.last.isSpeaker, isTrue);
    controller.editBridgeTurn(
      controller.bridgeTurns.length - 1,
      'Bringing water right now.',
    );
    expect(controller.bridgeTurns.last.text, 'Bringing water right now.');
    controller.deleteBridgeTurn(controller.bridgeTurns.length - 1);

    // Show raw sign tokens toggle is off by default.
    expect(controller.showRawSignTokens, isFalse);
    controller.setShowRawSignTokens(true);
    expect(controller.showRawSignTokens, isTrue);

    controller.dispose();
  });

  test('online camera processing requires explicit session consent', () async {
    final controller = GestureMindController(
      continuousTranslationService: ContinuousIslTranslationService(
        backend: _TestContinuousBackend(),
      ),
      initialMode: GestureRecognitionMode.islConversation,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
    );
    expect(controller.islEngine, GestureIslEngine.offline);
    await controller.start();
    controller.setIslEngine(GestureIslEngine.openVocab);
    expect(controller.cloudProcessingActive, isFalse);
    expect(await controller.finishCloudUtterance(), isFalse);
    controller.processConversationInferenceForTest(
      hands: [HandObservation.fromMediaPipe(uprightHand(), 'Right')],
      timestampMs: 100,
      observedTokens: const ['NEED', 'WATER'],
    );
    controller.finishCurrentUtterance();
    expect(controller.liveSubtitle.hasText, isFalse);
    controller.setCloudConsent(true);
    expect(controller.cloudProcessingActive, isTrue);
    controller.setCloudConsent(false);
    expect(controller.cloudProcessingActive, isFalse);
    controller.dispose();
  });

  test('islConversation auto-finalizes on pause without observedTokens, keeps draft unconfirmed and unsspoken, and resets buffer cleanly between sentences', () async {
    var now = DateTime(2026, 11, 28, 12, 5, 0);
    final spoken = <String>[];
    AppVoice.enabled = true;
    AppVoice.audioDuckingEnabled = false;
    AppVoice.clock = () => now;
    AppVoice.stopOverride = () async {};
    AppVoice.rateOverride = (_) async {};
    AppVoice.speakerOverride = (msg) async => spoken.add(msg);

    final recordingBackend = _SequenceCountingContinuousBackend();
    final controller = GestureMindController(
      continuousTranslationService: ContinuousIslTranslationService(
        backend: recordingBackend,
      ),
      initialMode: GestureRecognitionMode.islConversation,
      cameraPermission: () async => true,
      cameraEnumerator: () async => [frontCamera],
      cameraFactory: (_) => FakeCameraSession(frontCamera),
      landmarkerFactory: () async => FakeHandLandmarkerSession(),
      poseLandmarkerFactory: () async => FakePoseLandmarkerSession(),
      clock: () => now,
    );
    controller.setIslEngine(GestureIslEngine.offline);
    controller.setAutoSpeakConfirmedTranslation(true);
    await controller.start();

    List<NormalizedLandmark> shiftedHand(double dx) => [
          for (var i = 0; i < 21; i++)
            NormalizedLandmark(
              x: 0.3 + dx + i * 0.002,
              y: 0.5 + i * 0.002,
              z: 0.0,
            ),
        ];

    // Utterance 1: 4 moving frames (continuous motion, zero explicit per-frame tokens!)
    for (var i = 0; i < 4; i++) {
      controller.processConversationInferenceForTest(
        hands: [HandObservation.fromMediaPipe(shiftedHand(i * 0.06), 'Right')],
        timestampMs: 100 + i * 60,
      );
    }
    expect(controller.liveSubtitle.status, SubtitleStatus.partial);
    expect(controller.temporalBufferedFrames, 4);

    // Pause > 850 ms with no hands triggers automatic utterance finalization!
    controller.processConversationInferenceForTest(
      hands: const [],
      timestampMs: 1400,
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.signingPhase, ContinuousSigningPhase.finalizedUtterance);
    expect(controller.liveSubtitle.status, SubtitleStatus.finalized);
    // No automatic transcript entry and no automatic speech of an unverified draft.
    expect(controller.conversationTranscript, isEmpty);
    expect(spoken, isEmpty);
    // Explicit signer confirmation is required before transcript/speech.
    controller.confirmCurrentSubtitle();
    await Future<void>.delayed(Duration.zero);
    expect(controller.conversationTranscript.length, 1);
    expect(controller.conversationTranscript.first.confirmed, isTrue);
    expect(spoken, ['I need water.']);
    // Buffer resets automatically after commit so Sentence 1 cannot bleed into Sentence 2.
    expect(controller.temporalBufferedFrames, 0);

    // Verify editing transcript notifies listeners even though length stays 1.
    var notifications = 0;
    controller.addListener(() => notifications++);
    controller.editTranscriptEntry(
      controller.conversationTranscript.first.id,
      'Edited sentence one.',
    );
    expect(notifications, 1);
    expect(controller.conversationTranscript.first.englishText, 'Edited sentence one.');

    // Utterance 2 starts cleanly with empty prior buffer.
    for (var i = 0; i < 4; i++) {
      controller.processConversationInferenceForTest(
        hands: [HandObservation.fromMediaPipe(shiftedHand(i * 0.06), 'Right')],
        timestampMs: 2000 + i * 60,
      );
    }
    expect(controller.temporalBufferedFrames, 4);

    controller.dispose();
  });
}

class _SequenceCountingContinuousBackend implements ContinuousTranslationBackend {
  @override
  String get modelVersion => 'test-continuous-seq-v1';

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
      englishText: 'I need water.',
      signTokens: const ['i', 'need', 'water'],
      confidence: 0.92,
      isUncertain: false,
      isPartial: isPartial,
      modelVersion: modelVersion,
    );
  }
}

class _TestContinuousBackend implements ContinuousTranslationBackend {
  @override
  String get modelVersion => 'test-continuous-v1';

  @override
  List<String> get supportedDomains => const ['medical', 'daily'];

  @override
  ContinuousTranslationResult? translateSequence({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) {
    return ContinuousTranslationResult(
      englishText: 'I need water.',
      signTokens: observedTokens.isEmpty ? const ['NEED', 'WATER'] : observedTokens,
      confidence: 0.91,
      isUncertain: false,
      isPartial: isPartial,
      modelVersion: modelVersion,
    );
  }
}
