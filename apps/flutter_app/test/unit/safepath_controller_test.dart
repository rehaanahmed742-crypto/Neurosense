import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
}
