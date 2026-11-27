import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/biosense/data/audio_capture.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_controller.dart';

class FakeCapture implements AudioCapture {
  bool granted = true;
  String? stopPath;
  String? startedPath;
  bool throwOnStop = false;
  bool createFileOnStart = false;
  Completer<String?>? stopCompleter;
  int startCount = 0;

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
    if (stopCompleter != null) return stopCompleter!.future;
    if (throwOnStop) throw StateError('recorder failure');
    return stopPath;
  }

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
}
