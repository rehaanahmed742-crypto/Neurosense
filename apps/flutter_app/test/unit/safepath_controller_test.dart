import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/safepath/domain/depth_estimator.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_controller.dart';

class FakeDepthEstimator implements DepthEstimator {
  int initializeCalls = 0;
  int estimateCalls = 0;
  int disposeCalls = 0;

  Future<void> Function()? onInitialize;
  Future<DepthEstimationResult> Function(String path)? onEstimate;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (onInitialize != null) {
      await onInitialize!();
    }
  }

  @override
  Future<DepthEstimationResult> estimateFile(String imagePath) async {
    estimateCalls++;
    if (onEstimate != null) {
      return onEstimate!(imagePath);
    }
    const width = 6;
    const height = 6;
    final grid = List<double>.filled(width * height, 40.0);
    for (var y = 1; y < 5; y++) {
      for (var x = 2; x < 4; x++) {
        grid[y * width + x] = 350.0;
      }
    }
    return DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: grid,
      zoneSummary: summarizeDisparityGrid(grid, width: width, height: height),
      meanLuma: 0.5,
      inferenceMs: 32,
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
  Future<String> Function()? onCapture;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<String> capture() async {
    captureCalls++;
    if (onCapture != null) return onCapture!();
    return '/tmp/safepath_fake.jpg';
  }

  @override
  Object? get previewController => null;

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class FakeAlertService implements ObstacleAlertService {
  final List<String> vibrations = [];
  final List<String> tones = [];
  int disposeCalls = 0;

  @override
  Future<void> vibrate(String urgency) async {
    vibrations.add(urgency);
  }

  @override
  Future<void> playTone(String urgency) async {
    tones.add(urgency);
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class FakeObstacleDetector implements ObjectDetectorService {
  int initializeCalls = 0;
  int detectCalls = 0;
  int disposeCalls = 0;
  DetectionResult Function(String path)? onDetect;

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
          score: 0.88,
          left: 110,
          top: 60,
          right: 190,
          bottom: 240,
        ),
      ],
      imageWidth: 300,
      imageHeight: 300,
    );
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppVoice.resetForTest();
  });

  test('initializes, scans surroundings, deletes previous temp file, and clears cleanly', () async {
    final dir = await Directory.systemTemp.createTemp('safepath_ctrl_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    var idx = 0;
    final capture = FakeCapture()
      ..onCapture = () async {
        final f = File('${dir.path}/scan_${idx++}.jpg');
        await f.writeAsBytes([1, 2, 3]);
        return f.path;
      };
    final estimator = FakeDepthEstimator();
    final controller = SafePathController(estimator: estimator, capture: capture);

    await controller.initialize();
    expect(controller.status, SafePathStatus.ready);
    expect(estimator.initializeCalls, 1);
    expect(capture.initializeCalls, 1);

    await controller.scanSurroundings();
    expect(controller.status, SafePathStatus.result);
    expect(controller.hasResult, isTrue);
    expect(controller.latestResult!.zoneSummary.dominantZone, DepthZone.center);
    final firstPath = controller.imagePath!;
    expect(File(firstPath).existsSync(), isTrue);

    await controller.scanSurroundings();
    expect(File(firstPath).existsSync(), isFalse);

    controller.clear();
    expect(controller.hasResult, isFalse);
    expect(controller.status, SafePathStatus.ready);
    controller.dispose();
  });

  test('lifecycle pause cancels interval scan and releases resources', () async {
    final estimator = FakeDepthEstimator();
    final capture = FakeCapture();
    final controller = SafePathController(estimator: estimator, capture: capture);
    await controller.initialize();
    controller.setIntervalScan(true);
    expect(controller.intervalScanEnabled, isTrue);

    controller.handleLifecycleChange(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);

    expect(controller.status, SafePathStatus.idle);
    expect(controller.intervalScanEnabled, isFalse);
    expect(estimator.disposeCalls, greaterThanOrEqualTo(1));
    expect(capture.disposeCalls, greaterThanOrEqualTo(1));
    controller.dispose();
  });

  test('timeout during scan surfaces error state cleanly', () async {
    final estimator = FakeDepthEstimator()
      ..onEstimate = (_) => Completer<DepthEstimationResult>().future;
    final controller = SafePathController(
      estimator: estimator,
      capture: FakeCapture(),
      operationTimeout: const Duration(milliseconds: 20),
    );
    await controller.initialize();
    await controller.scanSurroundings();
    expect(controller.status, SafePathStatus.error);
    expect(controller.errorCode, 'timeout');
    controller.dispose();
  });

  test('autoStartScan starts continuous monitoring, emits hardware alerts, and merges COCO obstacles', () async {
    AppVoice.resetForTest();
    AppVoice.enabled = true;
    final spoken = <String>[];
    AppVoice.speakerOverride = (text) async => spoken.add(text);

    final alertService = FakeAlertService();
    final obstacleDetector = FakeObstacleDetector();
    var now = DateTime(2026, 11, 27, 12, 0, 0);
    AppVoice.clock = () => now;

    final controller = SafePathController(
      estimator: FakeDepthEstimator(),
      capture: FakeCapture(),
      alertService: alertService,
      obstacleDetector: obstacleDetector,
      autoStartScan: true,
      clock: () => now,
    );

    await controller.initialize();
    expect(controller.status, SafePathStatus.result);
    expect(controller.intervalScanEnabled, isTrue);
    expect(controller.hapticAlertEnabled, isTrue);
    expect(controller.soundAlertEnabled, isTrue);
    expect(obstacleDetector.initializeCalls, 1);
    expect(obstacleDetector.detectCalls, 1);
    expect(controller.latestObstacles, hasLength(1));
    expect(controller.latestObstacles.first.label, 'chair');
    expect(controller.voiceSummary(), contains('Obstacles detected: chair (middle)'));
    expect(controller.voiceSummary(), contains('not distance in meters'));

    // Initial auto-scan (fromInterval: true) triggers hardware vibration, tone, and spoken alert.
    expect(alertService.vibrations, ['high']);
    expect(alertService.tones, ['high']);
    expect(spoken, hasLength(1));
    expect(spoken.first, contains('chair (middle)'));

    // Interval scan after cooldown speaks and triggers alerts again.
    now = now.add(const Duration(seconds: 4));
    await controller.scanSurroundings(fromInterval: true);
    expect(alertService.vibrations, ['high', 'high']);
    expect(alertService.tones, ['high', 'high']);
    expect(spoken, hasLength(2));

    controller.dispose();
  });

  test('drop-off cue emits strong vibration, tone and spoken Stairs alert', () async {
    final dir = await Directory.systemTemp.createTemp('safepath_drop_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final capture = FakeCapture()
      ..onCapture = () async {
        final f = File('${dir.path}/drop.jpg');
        await f.writeAsBytes([1, 2, 3]);
        return f.path;
      };
    const width = 12;
    const height = 12;
    final grid = List<double>.filled(width * height, 50.0);
    for (var y = 4; y < 8; y++) {
      for (var x = 3; x < 10; x++) {
        grid[y * width + x] = 450.0;
      }
    }
    final estimator = FakeDepthEstimator()
      ..onEstimate = (_) async => DepthEstimationResult(
            width: width,
            height: height,
            disparityGrid: grid,
            zoneSummary: summarizeDisparityGrid(grid, width: width, height: height),
            meanLuma: 0.5,
            inferenceMs: 30,
            dropoff: analyzeDropoff(grid, width: width, height: height),
          );
    final alertService = FakeAlertService();
    final spoken = <String>[];
    AppVoice.enabled = true;
    AppVoice.speakerOverride = (message) async => spoken.add(message);
    final controller = SafePathController(
      estimator: estimator,
      capture: capture,
      alertService: alertService,
    );

    await controller.initialize();
    await controller.scanSurroundings();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.latestResult!.dropoff.hasDropoff, isTrue);
    // Two strong haptic pulses (immediate + delayed) and one high tone.
    expect(alertService.vibrations, ['high', 'high']);
    expect(alertService.tones, ['high']);
    expect(spoken.join(' '), contains('Stairs'));
    expect(spoken.join(' '), contains('Deep after'));
    controller.dispose();
  });
}
