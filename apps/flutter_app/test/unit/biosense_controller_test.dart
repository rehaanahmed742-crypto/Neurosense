import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/biosense/data/audio_capture.dart';
import 'package:neurosense_x/features/biosense/data/biosense_vision_service.dart';
import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_controller.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';

class FakeCapture implements AudioCapture {
  bool granted = true;
  String? stopPath;
  String? startedPath;
  bool throwOnStop = false;
  bool createFileOnStart = false;
  Completer<String?>? stopCompleter;
  int startCount = 0;
  int stopCount = 0;
  int disposeCount = 0;

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<void> startWav({
    required String path,
    required int sampleRate,
    required int channels,
  }) async {
    startCount++;
    startedPath = path;
    if (createFileOnStart) {
      File(path).writeAsBytesSync([1, 2, 3, 4]);
    }
  }

  @override
  Future<String?> stop() async {
    stopCount++;
    if (stopCompleter != null) return stopCompleter!.future;
    if (throwOnStop) throw StateError('recorder failure');
    return stopPath;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

class FakeCameraSession implements BioSenseCameraSession {
  FakeCameraSession({
    this.snapshotFiles = const [],
    this.sensorOrientation = 0,
    this.lensDirection = CameraLensDirection.back,
    this.deviceOrientation = DeviceOrientation.portraitUp,
  });

  final List<String> snapshotFiles;
  final int sensorOrientation;
  final CameraLensDirection lensDirection;
  @override
  final DeviceOrientation deviceOrientation;

  int initializeCount = 0;
  int startStreamCount = 0;
  int stopStreamCount = 0;
  int disposeCount = 0;
  int takePictureCount = 0;
  void Function(CameraImage image)? onFrame;
  bool _streaming = false;

  @override
  CameraController? get controller => null;

  @override
  CameraDescription get description => CameraDescription(
        name: 'fake-cam',
        lensDirection: lensDirection,
        sensorOrientation: sensorOrientation,
      );

  @override
  bool get isStreamingImages => _streaming;

  @override
  Future<void> initialize() async {
    initializeCount++;
  }

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) async {
    startStreamCount++;
    _streaming = true;
    onFrame = onAvailable;
  }

  @override
  Future<void> stopImageStream() async {
    stopStreamCount++;
    _streaming = false;
    onFrame = null;
  }

  @override
  Future<String> takePicture() async {
    final idx = takePictureCount;
    takePictureCount++;
    if (idx < snapshotFiles.length) {
      return snapshotFiles[idx];
    }
    throw StateError('No fake snapshot file available');
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    _streaming = false;
    onFrame = null;
  }
}

class FakeLiveDetector implements BioSenseLiveDetector {
  final StreamController<DetectionResult> _controller =
      StreamController<DetectionResult>.broadcast();

  int initializeCount = 0;
  RunningMode? lastMode;
  int detectAsyncCalls = 0;
  int detectFileCalls = 0;
  int disposeCount = 0;
  DetectionResult fileResult = const DetectionResult(
    objects: [],
    imageWidth: 640,
    imageHeight: 480,
  );

  @override
  Stream<DetectionResult> get results => _controller.stream;

  @override
  Future<void> initialize({RunningMode runningMode = RunningMode.liveStream}) async {
    initializeCount++;
    lastMode = runningMode;
  }

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {
    detectAsyncCalls++;
  }

  void emitResult(DetectionResult result) {
    if (!_controller.isClosed) {
      _controller.add(result);
    }
  }

  @override
  Future<DetectionResult> detectFile(
    String imagePath, {
    int rotationDegrees = 0,
  }) async {
    detectFileCalls++;
    return fileResult;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    await _controller.close();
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
  final int bytesPerRow;

  @override
  int? get bytesPerPixel => 1;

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

CameraImage _validYuvCameraImage({int width = 4, int height = 4}) {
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

MlpEngine tinyEngine() {
  final manifest = {
    'format_version': 1,
    'model_version': 'test-26',
    'name': 'test',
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
        'units': 2,
        'activation': 'softmax',
        'weights': List<List<double>>.generate(26, (_) => [0.1, -0.1]),
        'biases': [0.0, 0.0],
      },
    ],
    'output': {'activation': 'softmax', 'labels': ['dog', 'cat']},
    'metrics': {},
  };
  return MlpEngine(parseManifest(manifest));
}

MlpEngine confidentDogEngine() {
  final manifest = {
    'format_version': 1,
    'model_version': 'test-dog',
    'name': 'test-dog',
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
        'units': 2,
        'activation': 'softmax',
        'weights': List<List<double>>.generate(26, (_) => [0.0, 0.0]),
        'biases': [3.0, -3.0],
      },
    ],
    'output': {'activation': 'softmax', 'labels': ['dog', 'cat']},
    'metrics': {},
  };
  return MlpEngine(parseManifest(manifest));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late String wavPath;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppVoice.resetForTest();
    temp = Directory.systemTemp.createTempSync('biosense-test-');
    wavPath = '${temp.path}/clip.wav';
    File('test/fixtures/test_audio.wav').copySync(wavPath);
  });

  tearDown(() {
    AppVoice.resetForTest();
    debugDefaultTargetPlatformOverride = null;
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  test('permission denial produces an error state', () async {
    final controller = BioSenseController(
      capture: FakeCapture(),
      microphonePermission: () async => false,
      engine: tinyEngine(),
    );
    await controller.start();
    expect(controller.status, BioSenseStatus.error);
    expect(controller.errorMessage, contains('denied'));
    controller.dispose();
  });

  test('recording and analysis complete and delete the clip', () async {
    final capture = FakeCapture()..stopPath = wavPath;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );
    await controller.start();
    expect(controller.status, BioSenseStatus.recording);
    await controller.stopAndAnalyze();
    expect(controller.status, BioSenseStatus.result);
    expect(controller.prediction, isNotNull);
    expect(controller.featureCount, 26);
    expect(File(wavPath).existsSync(), isFalse, reason: 'recording must be deleted');
    controller.dispose();
  });

  test('reset returns to idle', () async {
    final controller = BioSenseController(
      capture: FakeCapture()..stopPath = wavPath,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );
    await controller.start();
    await controller.stopAndAnalyze();
    controller.reset();
    expect(controller.status, BioSenseStatus.idle);
    expect(controller.prediction, isNull);
    controller.dispose();
  });

  test('dispose mid-recording deletes active temporary WAV file', () async {
    final capture = FakeCapture()..createFileOnStart = true;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(controller.status, BioSenseStatus.recording);
    expect(File(capture.startedPath!).existsSync(), isTrue);

    controller.dispose();
    expect(File(capture.startedPath!).existsSync(), isFalse);
  });

  test('stop throwing deletes active temporary WAV file and sets error state', () async {
    final capture = FakeCapture()
      ..createFileOnStart = true
      ..throwOnStop = true;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(File(capture.startedPath!).existsSync(), isTrue);

    await controller.stopAndAnalyze();
    expect(controller.status, BioSenseStatus.error);
    expect(File(capture.startedPath!).existsSync(), isFalse);
    controller.dispose();
  });

  test('stop returning null deletes active temporary WAV file and sets error state', () async {
    final capture = FakeCapture()
      ..createFileOnStart = true
      ..stopPath = null;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(File(capture.startedPath!).existsSync(), isTrue);

    await controller.stopAndAnalyze();
    expect(controller.status, BioSenseStatus.error);
    expect(controller.errorMessage, contains('no audio file'));
    expect(File(capture.startedPath!).existsSync(), isFalse);
    controller.dispose();
  });

  test('start is guarded while analyzing', () async {
    final stopCompleter = Completer<String?>();
    final capture = FakeCapture()..stopCompleter = stopCompleter;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(capture.startCount, 1);

    final stopFuture = controller.stopAndAnalyze();
    expect(controller.status, BioSenseStatus.analyzing);

    await controller.start();
    expect(capture.startCount, 1, reason: 'start() must ignore calls during analyzing');

    stopCompleter.complete(wavPath);
    await stopFuture;
    expect(controller.status, BioSenseStatus.result);
    controller.dispose();
  });

  test('lifecycle paused mid-recording aborts and deletes temp WAV', () async {
    final capture = FakeCapture()..createFileOnStart = true;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(File(capture.startedPath!).existsSync(), isTrue);

    controller.handleLifecycleForTest(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);

    expect(controller.status, BioSenseStatus.idle);
    expect(File(capture.startedPath!).existsSync(), isFalse);
    controller.dispose();
  });

  test('history stores non-audio summaries bounded to maxHistoryEntries and survives reset', () async {
    final capture = FakeCapture()..stopPath = wavPath;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => true,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    for (var i = 0; i < 12; i++) {
      File('test/fixtures/test_audio.wav').copySync(wavPath);
      await controller.start();
      await controller.stopAndAnalyze();
    }

    expect(controller.history.length, BioSenseController.maxHistoryEntries);
    expect(controller.history.first.featureCount, 26);
    expect(controller.history.first.label, isNotEmpty);

    controller.reset();
    expect(controller.status, BioSenseStatus.idle);
    expect(controller.prediction, isNull);
    expect(controller.history.length, BioSenseController.maxHistoryEntries);
    controller.dispose();
  });

  test('retry recovers from error state into recording', () async {
    var allowPermission = false;
    final capture = FakeCapture()..stopPath = wavPath;
    final controller = BioSenseController(
      capture: capture,
      microphonePermission: () async => allowPermission,
      temporaryPath: () async => temp.path,
      engine: tinyEngine(),
    );

    await controller.start();
    expect(controller.status, BioSenseStatus.error);

    allowPermission = true;
    await controller.retry();
    expect(controller.status, BioSenseStatus.recording);
    expect(controller.errorMessage, isNull);
    expect(capture.startCount, 1);
    controller.dispose();
  });

  group('BioSense 2.0 modes, tracking, throttling, fusion & voice', () {
    test('mode switching releases previous sessions, deletes temp files, and resets tracker', () async {
      final camera = FakeCameraSession();
      final detector = FakeLiveDetector();
      final capture = FakeCapture()..createFileOnStart = true;

      final controller = BioSenseController(
        capture: capture,
        microphonePermission: () async => true,
        temporaryPath: () async => temp.path,
        engine: confidentDogEngine(),
        cameraSessionFactory: () async => camera,
        liveDetector: detector,
      );

      // Start audio scan, then switch to liveVision.
      await controller.start();
      expect(controller.isAudioRecording, isTrue);
      final recordedWav = capture.startedPath!;
      expect(File(recordedWav).existsSync(), isTrue);

      await controller.setMode(BioSenseOperatingMode.liveVision);
      expect(controller.mode, BioSenseOperatingMode.liveVision);
      expect(controller.status, BioSenseStatus.idle);
      expect(capture.stopCount, 1);
      expect(File(recordedWav).existsSync(), isFalse);
      expect(controller.prediction, isNull);

      // Start live vision, confirm a person, then switch to snapshot and back.
      await controller.start();
      expect(controller.isCameraStreaming, isTrue);
      expect(camera.startStreamCount, 1);

      const frameResult = DetectionResult(
        objects: [
          DetectedObject(
            label: 'person',
            score: 0.90,
            left: 50,
            top: 50,
            right: 160,
            bottom: 300,
          ),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );
      controller.processDetectionResultForTest(frameResult);
      controller.processDetectionResultForTest(frameResult);
      expect(controller.counts.visiblePeople, 1);
      expect(controller.entities.single.trackId, 'Person #1');

      await controller.setMode(BioSenseOperatingMode.audioScan);
      expect(controller.mode, BioSenseOperatingMode.audioScan);
      expect(camera.stopStreamCount, 1);
      expect(camera.disposeCount, 1);
      expect(controller.isCameraStreaming, isFalse);
      expect(controller.entities, isEmpty);
      expect(controller.counts.visiblePeople, 0);

      controller.dispose();
    });

    test('live vision throttles excess frames before pixel conversion, tracks, and pauses/resumes', () async {
      var now = DateTime.utc(2026, 11, 27, 12, 0, 0);
      final camera = FakeCameraSession();
      final detector = FakeLiveDetector();

      final controller = BioSenseController(
        initialMode: BioSenseOperatingMode.liveVision,
        cameraSessionFactory: () async => camera,
        liveDetector: detector,
        minDetectionInterval: const Duration(milliseconds: 400),
        clock: () => now,
      );

      await controller.start();
      expect(controller.status, BioSenseStatus.recording);
      expect(controller.isCameraStreaming, isTrue);

      // Frame 1 at t=0 -> dispatched.
      controller.processFrameForTest(_validYuvCameraImage());
      expect(detector.detectAsyncCalls, 1);
      expect(controller.droppedThrottledFrames, 0);

      // Frame 2 at t=150ms (< 400ms) -> dropped before pixel conversion.
      now = now.add(const Duration(milliseconds: 150));
      controller.processFrameForTest(_validYuvCameraImage());
      expect(detector.detectAsyncCalls, 1);
      expect(controller.droppedThrottledFrames, 1);

      // Emit detection result for Frame 1 -> unconfirmed yet (minHitsToConfirm = 2).
      detector.emitResult(
        const DetectionResult(
          objects: [
            DetectedObject(label: 'person', score: 0.88, left: 60, top: 40, right: 160, bottom: 280),
            DetectedObject(label: 'dog', score: 0.82, left: 320, top: 200, right: 440, bottom: 350),
          ],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.entities, isEmpty);

      // Advance past 400ms -> Frame 3 dispatched and result confirmed on 2nd hit.
      now = now.add(const Duration(milliseconds: 300));
      controller.processFrameForTest(_validYuvCameraImage());
      expect(detector.detectAsyncCalls, 2);

      detector.emitResult(
        const DetectionResult(
          objects: [
            DetectedObject(label: 'person', score: 0.90, left: 65, top: 42, right: 165, bottom: 282),
            DetectedObject(label: 'dog', score: 0.85, left: 325, top: 205, right: 445, bottom: 355),
          ],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.counts.visiblePeople, 1);
      expect(controller.counts.visibleAnimals, 1);
      expect(controller.counts.animalCategoryCounts, {'dog': 1});
      expect(controller.entities.map((e) => e.trackId), ['Person #1', 'Dog #1']);
      expect(controller.fusedState.summaryText, contains('One person is visible'));
      expect(controller.fusedState.summaryText, contains('One dog is visible'));

      // Pause & resume.
      await controller.pauseVision();
      expect(controller.status, BioSenseStatus.paused);
      expect(controller.isPaused, isTrue);
      expect(camera.stopStreamCount, 1);

      await controller.resumeVision();
      expect(controller.status, BioSenseStatus.recording);
      expect(controller.isCameraStreaming, isTrue);
      expect(camera.startStreamCount, 2);

      await controller.stop();
      expect(controller.status, BioSenseStatus.idle);
      expect(camera.disposeCount, 1);

      controller.dispose();
    });

    test('snapshot capture runs still-image detection and deletes temp file on clear and dispose', () async {
      final snap1 = '${temp.path}/snap1.jpg';
      final snap2 = '${temp.path}/snap2.jpg';
      File(snap1).writeAsBytesSync([0xFF, 0xD8, 0xFF]);
      File(snap2).writeAsBytesSync([0xFF, 0xD8, 0xFF]);

      final camera = FakeCameraSession(snapshotFiles: [snap1, snap2]);
      final detector = FakeLiveDetector()
        ..fileResult = const DetectionResult(
          objects: [
            DetectedObject(label: 'cat', score: 0.84, left: 100, top: 120, right: 240, bottom: 300),
          ],
          imageWidth: 640,
          imageHeight: 480,
        );

      final controller = BioSenseController(
        initialMode: BioSenseOperatingMode.snapshot,
        cameraSessionFactory: () async => camera,
        liveDetector: detector,
      );

      await controller.captureSnapshot();
      expect(controller.status, BioSenseStatus.result);
      expect(detector.lastMode, RunningMode.image);
      expect(detector.detectFileCalls, 1);
      expect(controller.counts.visibleAnimals, 1);
      expect(controller.entities.single.trackId, 'Cat #1');
      expect(controller.snapshotImagePath, snap1);
      expect(File(snap1).existsSync(), isTrue);

      // Second snapshot deletes first snapshot.
      await controller.captureSnapshot();
      expect(File(snap1).existsSync(), isFalse);
      expect(controller.snapshotImagePath, snap2);
      expect(File(snap2).existsSync(), isTrue);

      controller.clearResults();
      expect(controller.snapshotImagePath, isNull);
      expect(File(snap2).existsSync(), isFalse);
      expect(controller.entities, isEmpty);

      // Recreate snap2 to verify dispose cleanup as well.
      File(snap2).writeAsBytesSync([0xFF, 0xD8, 0xFF]);
      camera.snapshotFiles.length; // reuse via fresh camera if needed
      final snap3 = '${temp.path}/snap3.jpg';
      File(snap3).writeAsBytesSync([0xFF, 0xD8, 0xFF]);
      final camera2 = FakeCameraSession(snapshotFiles: [snap3]);
      final c2 = BioSenseController(
        initialMode: BioSenseOperatingMode.snapshot,
        cameraSessionFactory: () async => camera2,
        liveDetector: detector,
      );
      await c2.captureSnapshot();
      expect(File(snap3).existsSync(), isTrue);
      c2.dispose();
      expect(File(snap3).existsSync(), isFalse);

      controller.dispose();
    });

    test('multimodal fusion combines live vision with audio scan and expires audio after 8s', () async {
      var now = DateTime.utc(2026, 11, 27, 12, 0, 0);
      final camera = FakeCameraSession();
      final detector = FakeLiveDetector();
      final capture = FakeCapture()..stopPath = wavPath;

      final controller = BioSenseController(
        initialMode: BioSenseOperatingMode.multimodal,
        capture: capture,
        microphonePermission: () async => true,
        temporaryPath: () async => temp.path,
        engine: confidentDogEngine(),
        cameraSessionFactory: () async => camera,
        liveDetector: detector,
        clock: () => now,
      );

      await controller.start();
      expect(controller.isCameraStreaming, isTrue);

      // Confirm 1 dog visually (2 hits).
      const dogResult = DetectionResult(
        objects: [
          DetectedObject(label: 'dog', score: 0.90, left: 260, top: 180, right: 380, bottom: 360),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );
      controller.processDetectionResultForTest(dogResult);
      controller.processDetectionResultForTest(dogResult);
      expect(controller.counts.visibleAnimals, 1);

      // Scan audio window concurrently.
      await controller.scanAudioWindow();
      expect(controller.isAudioRecording, isTrue);
      await controller.stopAndAnalyze();

      expect(controller.audioResult, isNotNull);
      expect(controller.voiceActivity, isNotNull);
      expect(controller.audioDiagnostics, isNotNull);
      expect(controller.fusedState.audioExpired, isFalse);
      expect(controller.fusedState.summaryText, contains('One dog is visible'));
      expect(controller.fusedState.summaryText, contains('A possible dog sound was also detected.'));

      // Advance clock by 9 seconds and process a vision frame -> audio expires!
      now = now.add(const Duration(seconds: 9));
      controller.processDetectionResultForTest(dogResult);
      expect(controller.fusedState.audioExpired, isTrue);
      expect(controller.fusedState.audioResult, isNull);
      expect(controller.fusedState.summaryText, isNot(contains('sound was also detected')));

      controller.dispose();
    });

    test('voice feedback speaks on demand, suppresses duplicates, and respects cooldown', () async {
      var now = DateTime.utc(2026, 11, 27, 12, 0, 0);
      final spoken = <String>[];
      var stopped = 0;
      double? appliedRate;

      AppVoice.speakerOverride = (text) async => spoken.add(text);
      AppVoice.stopOverride = () async => stopped++;
      AppVoice.rateOverride = (rate) async => appliedRate = rate;

      final camera = FakeCameraSession();
      final detector = FakeLiveDetector();

      final controller = BioSenseController(
        initialMode: BioSenseOperatingMode.liveVision,
        cameraSessionFactory: () async => camera,
        liveDetector: detector,
        clock: () => now,
      );

      // Explicit speak & stop.
      await controller.speakSummary(rate: 0.85);
      expect(appliedRate, 0.85);
      expect(spoken.length, 1);
      await controller.stopSpeaking();
      expect(stopped, greaterThanOrEqualTo(1));

      // Enable auto-announce with 4s cooldown.
      controller.toggleVoiceFeedback(true);
      expect(controller.autoAnnounceEnabled, isTrue);
      controller.setAnnouncementCooldown(const Duration(seconds: 4));

      await controller.start();

      // Confirm 1 person -> announces once (at t=0).
      const onePerson = DetectionResult(
        objects: [
          DetectedObject(label: 'person', score: 0.90, left: 50, top: 50, right: 150, bottom: 300),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );
      controller.processDetectionResultForTest(onePerson);
      controller.processDetectionResultForTest(onePerson);
      await Future<void>.delayed(Duration.zero);
      expect(spoken.length, 2);

      // Change count within cooldown (1s later) -> suppressed by 4s cooldown.
      now = now.add(const Duration(seconds: 1));
      const twoPeople = DetectionResult(
        objects: [
          DetectedObject(label: 'person', score: 0.90, left: 70, top: 50, right: 170, bottom: 300),
          DetectedObject(label: 'person', score: 0.88, left: 300, top: 50, right: 400, bottom: 300),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );
      controller.processDetectionResultForTest(twoPeople);
      controller.processDetectionResultForTest(twoPeople);
      await Future<void>.delayed(Duration.zero);
      expect(spoken.length, 2);

      // Advance past 4s cooldown and re-observe changed scene (twoPeople) -> announces!
      now = now.add(const Duration(seconds: 5));
      controller.processDetectionResultForTest(twoPeople);
      await Future<void>.delayed(Duration.zero);
      expect(spoken.length, 3);

      // Same count/class even 10s later -> duplicate suppressed.
      now = now.add(const Duration(seconds: 10));
      const twoPeopleMoved = DetectionResult(
        objects: [
          DetectedObject(label: 'person', score: 0.91, left: 80, top: 50, right: 180, bottom: 300),
          DetectedObject(label: 'person', score: 0.89, left: 310, top: 50, right: 410, bottom: 300),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );
      controller.processDetectionResultForTest(twoPeopleMoved);
      await Future<void>.delayed(Duration.zero);
      expect(spoken.length, 3);
      expect(spoken.last.toLowerCase(), isNot(contains('danger')));
      expect(spoken.last.toLowerCase(), isNot(contains('hazard')));

      controller.dispose();
    });

    test('camera permission denial sets permission error and retry recovers', () async {
      var allowCamera = false;
      final camera = FakeCameraSession();
      final detector = FakeLiveDetector();

      final controller = BioSenseController(
        initialMode: BioSenseOperatingMode.liveVision,
        cameraSessionFactory: () async {
          if (!allowCamera) {
            throw const CameraPermissionException('Camera permission denied');
          }
          return camera;
        },
        liveDetector: detector,
      );

      await controller.start();
      expect(controller.status, BioSenseStatus.error);
      expect(controller.errorCode, 'permission');
      expect(controller.errorMessage, contains('Camera permission denied'));

      allowCamera = true;
      await controller.retry();
      expect(controller.status, BioSenseStatus.recording);
      expect(controller.errorCode, isNull);
      expect(controller.isCameraStreaming, isTrue);

      controller.dispose();
    });
  });
}
