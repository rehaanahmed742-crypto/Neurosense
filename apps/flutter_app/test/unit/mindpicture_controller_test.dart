import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_controller.dart';

class FakeDetector implements ObjectDetectorService {
  int initializeCalls = 0;
  int detectCalls = 0;
  int disposeCalls = 0;

  Future<void> Function()? onInitialize;
  Future<DetectionResult> Function(String imagePath)? onDetect;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (onInitialize != null) {
      await onInitialize!();
    }
  }

  @override
  Future<DetectionResult> detect(String imagePath) async {
    detectCalls++;
    if (onDetect != null) {
      return onDetect!(imagePath);
    }
    return const DetectionResult(
      objects: [
        DetectedObject(
          label: 'chair',
          score: 0.87,
          left: 10,
          top: 20,
          right: 100,
          bottom: 100,
        ),
      ],
      imageWidth: 300,
      imageHeight: 400,
    );
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class FakeCapture implements ImageCapture {
  int initializeCalls = 0;
  int captureCalls = 0;
  int disposeCalls = 0;

  Future<void> Function()? onInitialize;
  Future<String> Function()? onCapture;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (onInitialize != null) {
      await onInitialize!();
    }
  }

  @override
  Future<String> capture() async {
    captureCalls++;
    if (onCapture != null) {
      return onCapture!();
    }
    return '/tmp/fake.jpg';
  }

  @override
  Object? get previewController => null;

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('captures an image and reports real detector output with honest position wording', () async {
    final controller = MindPictureController(
      detector: FakeDetector(),
      capture: FakeCapture(),
      imageWidth: 300,
    );
    await controller.initialize();
    expect(controller.status, MindPictureStatus.ready);

    await controller.captureAndAnalyze();
    expect(controller.status, MindPictureStatus.result);
    expect(controller.hasCaptured, isTrue);
    expect(controller.hasResult, isTrue);
    expect(controller.detections.single.label, 'chair');
    expect(controller.voiceDescription(), contains('chair'));
    expect(controller.voiceDescription(), contains('not distances'));
    expect(
      controller.detections.single.horizontalPosition(controller.imageWidth),
      'left side of the image',
    );

    controller.clear();
    expect(controller.hasResult, isFalse);
    expect(controller.hasCaptured, isFalse);
    controller.dispose();
  });

  test('detected object separates label from approximate position', () {
    const object = DetectedObject(
      label: 'bottle',
      score: 0.9,
      left: 200,
      top: 0,
      right: 290,
      bottom: 80,
    );
    expect(object.label, 'bottle');
    expect(object.horizontalPosition(300), 'right side of the image');
    expect(object.horizontalPosition(0), 'unknown');
  });

  test('updates imageWidth and imageHeight from detector for accurate horizontalPosition', () async {
    final detector = FakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [
              DetectedObject(
                label: 'cup',
                score: 0.91,
                left: 400,
                top: 100,
                right: 500,
                bottom: 200,
              ),
            ],
            imageWidth: 1200,
            imageHeight: 1600,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: FakeCapture(),
    );
    expect(controller.imageWidth, 640);
    expect(controller.imageHeight, 480);

    await controller.initialize();
    await controller.captureAndAnalyze();

    expect(controller.imageWidth, 1200);
    expect(controller.imageHeight, 1600);
    expect(
      controller.detections.single.horizontalPosition(controller.imageWidth),
      'middle of the image',
    );
    expect(controller.voiceDescription(), contains('middle of the image'));
    controller.dispose();
  });

  test('rejects duplicate initialize and captureAndAnalyze calls while busy', () async {
    final initCompleter = Completer<void>();
    final detectCompleter = Completer<DetectionResult>();
    final detector = FakeDetector()
      ..onInitialize = (() => initCompleter.future)
      ..onDetect = ((_) => detectCompleter.future);
    final capture = FakeCapture();
    final controller = MindPictureController(detector: detector, capture: capture);

    final firstInit = controller.initialize();
    final secondInit = controller.initialize();
    expect(controller.status, MindPictureStatus.initializing);
    initCompleter.complete();
    await Future.wait([firstInit, secondInit]);
    expect(detector.initializeCalls, 1);
    expect(capture.initializeCalls, 1);
    expect(controller.status, MindPictureStatus.ready);

    final firstCapture = controller.captureAndAnalyze();
    final secondCapture = controller.captureAndAnalyze();
    controller.clear(); // Must be ignored while analyzing.
    expect(controller.status, MindPictureStatus.analyzing);

    detectCompleter.complete(
      const DetectionResult(objects: [], imageWidth: 800, imageHeight: 600),
    );
    await Future.wait([firstCapture, secondCapture]);
    expect(capture.captureCalls, 1);
    expect(detector.detectCalls, 1);
    expect(controller.status, MindPictureStatus.result);
    controller.dispose();
  });

  test('disposes partial resources when capture initialization fails', () async {
    final detector = FakeDetector();
    final capture = FakeCapture()
      ..onInitialize = () async => throw const CameraPermissionException('Camera permission denied');
    final controller = MindPictureController(detector: detector, capture: capture);

    await controller.initialize();
    expect(controller.status, MindPictureStatus.error);
    expect(controller.errorCode, 'permission');
    expect(controller.lastFailedAction, MindPictureAction.initialize);
    expect(detector.disposeCalls, 1);
    expect(capture.disposeCalls, 1);
    controller.dispose();
  });

  test('handles TimeoutException on capture and retries capture without re-initializing', () async {
    var shouldHang = true;
    final detector = FakeDetector()
      ..onDetect = (_) async {
        if (shouldHang) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        return const DetectionResult(
          objects: [
            DetectedObject(
              label: 'book',
              score: 0.88,
              left: 100,
              top: 50,
              right: 200,
              bottom: 180,
            ),
          ],
          imageWidth: 800,
          imageHeight: 600,
        );
      };
    final capture = FakeCapture();
    final controller = MindPictureController(
      detector: detector,
      capture: capture,
      operationTimeout: const Duration(milliseconds: 30),
    );

    await controller.initialize();
    await controller.captureAndAnalyze();

    expect(controller.status, MindPictureStatus.error);
    expect(controller.errorCode, 'timeout');
    expect(controller.lastFailedAction, MindPictureAction.capture);
    expect(controller.errorMessage, 'Operation timed out. Please try again.');

    shouldHang = false;
    await controller.retryLastFailedAction();
    expect(detector.initializeCalls, 1);
    expect(controller.status, MindPictureStatus.result);
    expect(controller.detections.single.label, 'book');
    controller.dispose();
  });

  test('handles empty detections with hasCaptured true and honest voice wording', () async {
    final detector = FakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [],
            imageWidth: 640,
            imageHeight: 480,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: FakeCapture(),
    );

    await controller.initialize();
    await controller.captureAndAnalyze();

    expect(controller.status, MindPictureStatus.result);
    expect(controller.hasCaptured, isTrue);
    expect(controller.hasResult, isFalse);
    expect(controller.detections, isEmpty);
    expect(controller.voiceDescription(), 'No objects were detected.');
    controller.dispose();
  });

  test('dispose mid-async ignores late completions and deletes temp files', () async {
    final tempDir = Directory.systemTemp.createTempSync('mindpicture_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    var captureIndex = 0;
    File createTempFile() {
      captureIndex++;
      final file = File('${tempDir.path}/capture_$captureIndex.jpg');
      file.writeAsBytesSync([1, 2, 3]);
      return file;
    }

    final lateCompleter = Completer<DetectionResult>();
    var hang = false;
    final detector = FakeDetector()
      ..onDetect = (_) {
        if (hang) return lateCompleter.future;
        return Future.value(
          const DetectionResult(objects: [], imageWidth: 640, imageHeight: 480),
        );
      };
    final capture = FakeCapture()..onCapture = () async => createTempFile().path;
    final controller = MindPictureController(detector: detector, capture: capture);

    var notifications = 0;
    controller.addListener(() => notifications++);

    await controller.initialize();
    await controller.captureAndAnalyze();
    final firstFile = File(controller.imagePath!);
    expect(firstFile.existsSync(), isTrue);

    // Replacing capture deletes old temp file.
    await controller.captureAndAnalyze();
    final secondFile = File(controller.imagePath!);
    expect(firstFile.existsSync(), isFalse);
    expect(secondFile.existsSync(), isTrue);

    // Clear deletes current temp file.
    controller.clear();
    expect(secondFile.existsSync(), isFalse);

    // Dispose mid-async prevents late notification and deletes in-flight temp file.
    hang = true;
    final inFlight = controller.captureAndAnalyze();
    await Future<void>.delayed(Duration.zero);
    final countBeforeDispose = notifications;
    controller.dispose();

    lateCompleter.complete(
      const DetectionResult(objects: [], imageWidth: 640, imageHeight: 480),
    );
    await inFlight;

    expect(notifications, countBeforeDispose);
    expect(File('${tempDir.path}/capture_3.jpg').existsSync(), isFalse);
  });

  test('releases camera resources when app lifecycle pauses', () async {
    final detector = FakeDetector();
    final capture = FakeCapture();
    final controller = MindPictureController(detector: detector, capture: capture);

    await controller.initialize();
    expect(controller.status, MindPictureStatus.ready);

    controller.handleLifecycleChange(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, MindPictureStatus.idle);
    expect(detector.disposeCalls, 1);
    expect(capture.disposeCalls, 1);

    await controller.initialize();
    expect(controller.status, MindPictureStatus.ready);
    expect(detector.initializeCalls, 2);
    expect(capture.initializeCalls, 2);
    controller.dispose();
  });
}
