import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/biosense/data/audio_capture.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_controller.dart';

class FakeCapture implements AudioCapture {
  bool granted = true;
  String? stopPath;
  String? startedPath;

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<void> startWav({
    required String path,
    required int sampleRate,
    required int channels,
  }) async {
    startedPath = path;
  }

  @override
  Future<String?> stop() async => stopPath;

  @override
  Future<void> dispose() async {}
}

MlpEngine tinyEngine() {
  final manifest = {
    'format_version': 1,
    'model_version': 'test-26',
    'name': 'test',
    'input': {
      'name': 'mfcc',
      'size': 26,
      'normalization': {'mean': List<double>.filled(26, 0.0), 'std': List<double>.filled(26, 1.0)},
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late String wavPath;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    temp = Directory.systemTemp.createTempSync('biosense-test-');
    wavPath = '${temp.path}/clip.wav';
    File('test/fixtures/test_audio.wav').copySync(wavPath);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    temp.deleteSync(recursive: true);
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
  });
}
