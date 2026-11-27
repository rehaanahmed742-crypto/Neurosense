import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/biosense/data/audio_capture.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_controller.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_screen.dart';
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
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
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
}