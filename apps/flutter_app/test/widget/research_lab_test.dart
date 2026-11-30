import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/features/research_lab/presentation/research_lab_screen.dart';

ExperimentReport fakeReport({
  List<ClassMetric>? classes,
  List<List<int>>? confusionMatrix,
  String trainedAt = '2026-11-27T04:55:00Z',
}) {
  final effectiveClasses = classes ??
      const [
        ClassMetric('no_gesture', 0.91, 0.90, 0.905),
        ClassMetric('rooster', 0.50, 0.45, 0.474),
        ClassMetric('insects', 0.40, 0.42, 0.410),
      ];
  final effectiveMatrix = confusionMatrix ??
      const [
        [9, 1, 0],
        [1, 8, 1],
        [0, 2, 8],
      ];
  return ExperimentReport(
    name: 'test-model',
    version: 'v1',
    inputSize: 4,
    experimentId: 'test',
    datasetSource: 'Test source',
    accuracy: 0.5,
    macroF1: 0.4,
    trainSamples: 10,
    valSamples: 5,
    testSamples: 5,
    classes: effectiveClasses,
    confusionMatrix: effectiveMatrix,
    trainedAt: trainedAt,
  );
}

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Research Lab displays only provider-supplied real metrics', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        experimentReportsProvider.overrideWith((ref) async => [fakeReport()]),
        permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: const Scaffold(body: ResearchLabScreen()),
      ),
    ));
    await _settleAsync(tester);

    expect(find.text('Research Lab'), findsOneWidget);
    expect(find.text('test-model'), findsOneWidget);
    expect(find.text('50.00%'), findsOneWidget);
    expect(find.text('0.4000'), findsOneWidget);
    expect(find.text('Trained at: 2026-11-27T04:55:00Z'), findsOneWidget);
  });

  testWidgets('Confusion matrix displays full un-truncated class names', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        experimentReportsProvider.overrideWith((ref) async => [fakeReport()]),
        permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: const Scaffold(body: ResearchLabScreen()),
      ),
    ));
    await _settleAsync(tester);

    await tester.ensureVisible(find.text('Confusion matrix'));
    await tester.tap(find.text('Confusion matrix'));
    await tester.pumpAndSettle();

    expect(find.text('no_gesture'), findsWidgets);
    expect(find.text('rooster'), findsWidgets);
    expect(find.text('insects'), findsWidgets);
    expect(find.text('no_g'), findsNothing);
    expect(find.text('roos'), findsNothing);
    expect(find.text('inse'), findsNothing);
  });

  testWidgets('Model Registry & Transparency lists all NeuroSense X models honestly', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        experimentReportsProvider.overrideWith((ref) async => [fakeReport()]),
        permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: const Scaffold(body: ResearchLabScreen()),
      ),
    ));
    await _settleAsync(tester);

    expect(find.text('Model Registry & Transparency'), findsOneWidget);
    expect(find.textContaining('hagridv2-singlehand-mlp-v1'), findsWidgets);
    expect(find.textContaining('efficientdet-lite0-fp32-v1'), findsWidgets);
    expect(find.textContaining('mobileclip-s2-open-vocab-v1'), findsWidgets);
    expect(find.textContaining('biosense-esc50-mlp-v1'), findsWidgets);
    expect(find.textContaining('biosense-efficientdet-tracker-v2'), findsWidgets);
    expect(find.textContaining('biosense-vad-dsp-v1'), findsWidgets);
    expect(find.textContaining('yamnet-audioset-tflite'), findsWidgets);
    expect(find.textContaining('pose-landmarker-lite-fp16-v1'), findsWidgets);
    expect(find.textContaining('isl-bimanual-mlp-v1'), findsWidgets);
    expect(find.textContaining('isl-temporal-seq-v1'), findsWidgets);
    expect(find.textContaining('isl-proto-encoder-v1'), findsWidgets);
    expect(find.textContaining('asl-temporal-seq-v1'), findsWidgets);
    expect(find.textContaining('asl-proto-encoder-v1'), findsWidgets);
    expect(find.text('BioSense Visual Living-Being Detector & Tracker'), findsOneWidget);
    expect(find.text('BioSense Voice Activity Detector (DSP)'), findsOneWidget);
    expect(find.text('BioSense YAMNet AudioSet Classifier'), findsOneWidget);
    expect(find.text('BioSense Human Posture (MediaPipe Pose Landmarker Lite)'), findsOneWidget);
    expect(find.text('MobileCLIP-S2 (Open-Vocab)'), findsOneWidget);
    expect(find.text('ISL Prototype Encoder (10K Ready)'), findsOneWidget);
    expect(find.text('ASL Communication Words'), findsOneWidget);
    expect(find.text('ASL Prototype Encoder'), findsOneWidget);
    expect(find.text('SafePath Monocular Depth'), findsOneWidget);
    expect(find.text('Trained & Bundled'), findsNWidgets(2));
    expect(find.text('Bundled / Experimental'), findsNWidgets(7));
    expect(find.text('Trained & Experimental'), findsNWidgets(6));
    expect(find.text('Pipeline Ready / Unavailable'), findsNothing);
    expect(find.textContaining('midas-v2-1-small-fp32'), findsWidgets);
    expect(find.textContaining('Device-unverified'), findsWidgets);
    expect(find.textContaining('7.8 MB'), findsWidgets);
    expect(find.textContaining('13.8 MB'), findsWidgets);

    // BioSense 2.0 Subsystem Evaluation Breakdown loaded from committed JSON asset.
    expect(find.text('BioSense 2.0 Subsystem Evaluation Breakdown'), findsOneWidget);
    expect(find.textContaining('43.37% acc · 0.4300 macro-F1 · 83 clips'), findsOneWidget);
    expect(find.textContaining('not_measured_device_and_annotated_mobile_set_pending'), findsOneWidget);
    expect(find.textContaining('pose_landmarker_lite_bundled_mobile_eval_pending'), findsOneWidget);
    expect(find.textContaining('synthetic_dsp_verified_real_mobile_pending'), findsOneWidget);
  });

  testWidgets('Diagnostic export copies sanitized JSON and excludes user PII', (tester) async {
    SharedPreferences.setMockInitialValues({
      'visual_memory_observations_v1': jsonEncode([
        {
          'id': 'obs-secret',
          'objectName': 'secret keys near safe',
          'relativePosition': 'bedroom drawer',
          'confidence': 0.95,
          'createdAt': DateTime.now().toIso8601String(),
        },
      ]),
      'shared_context_messages_v1': jsonEncode([
        {
          'id': 'msg-secret',
          'text': 'private medical appointment message',
          'sender': 'non_speaking_user',
          'channel': 'isl',
          'createdAt': DateTime.now().toIso8601String(),
        },
      ]),
    });

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': copiedText};
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        experimentReportsProvider.overrideWith((ref) async => [fakeReport()]),
        permissionReaderProvider.overrideWithValue((permission) async {
          if (permission == Permission.camera) return DevicePermissionState.granted;
          return DevicePermissionState.denied;
        }),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: const Scaffold(body: ResearchLabScreen()),
      ),
    ));
    await _settleAsync(tester);

    await tester.ensureVisible(find.text('Copy diagnostic JSON'));
    await tester.tap(find.text('Copy diagnostic JSON'));
    await tester.pumpAndSettle();

    expect(copiedText, isNotNull);
    final decoded = jsonDecode(copiedText!) as Map<String, dynamic>;
    expect(decoded['schema'], 'neurosense_x_local_diagnostic_v1');
    expect(decoded['system_readiness'], isA<Map<String, dynamic>>());
    expect(decoded['model_registry'], isA<List<dynamic>>());
    expect(decoded['experiment_reports'], isA<List<dynamic>>());
    expect(decoded['biosense_v2_benchmark'], isA<Map<String, dynamic>>());

    // Never exports observation, conversation, camera, or microphone PII.
    expect(copiedText, isNot(contains('secret keys near safe')));
    expect(copiedText, isNot(contains('bedroom drawer')));
    expect(copiedText, isNot(contains('private medical appointment message')));

    // Preview sheet is opened cleanly.
    expect(find.text('Local Diagnostic Export'), findsWidgets);
  });

  test('experimentReportsProvider loads bundled isl-proto-encoder-v1 and asl-proto-encoder-v1 reports', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final reports = await container.read(experimentReportsProvider.future);
    final versions = reports.map((r) => r.version).toSet();
    expect(versions, contains('isl-proto-encoder-v1'));
    expect(versions, contains('asl-proto-encoder-v1'));

    final islProto = reports.firstWhere((r) => r.version == 'isl-proto-encoder-v1');
    expect(islProto.displayClassCount, 50);
    expect(islProto.recallAt1, closeTo(0.398876, 1e-4));
    expect(islProto.recallAt5, closeTo(0.730337, 1e-4));

    final aslProto = reports.firstWhere((r) => r.version == 'asl-proto-encoder-v1');
    expect(aslProto.displayClassCount, 36);
    expect(aslProto.recallAt1, closeTo(0.153684, 1e-4));
    expect(aslProto.recallAt5, closeTo(0.442105, 1e-4));

    final islContinuous = reports.firstWhere((r) => r.version == 'isl-continuous-translator-v6');
    expect(islContinuous.secondaryMetricLabel, 'Take-split BLEU-4');
    expect(islContinuous.primaryMetricLabel, 'Take-split exact match');
    expect(islContinuous.splitDescription, contains('signer independence unverified'));
    expect(islContinuous.classCountLabel, 'English tokens');
    expect(islContinuous.evaluationNote, contains('derived from English'));
    expect(islContinuous.accuracy, greaterThan(0.60));
    expect(islContinuous.macroF1, greaterThan(0.65));
    final diagnostic = jsonDecode(ResearchLabScreen.buildDiagnosticJson(
      reports: [islContinuous], bundledModels: const [], systemStatus: null,
    )) as Map<String, dynamic>;
    final report = (diagnostic['experiment_reports'] as List).single as Map<String, dynamic>;
    expect(report.containsKey('accuracy'), isFalse);
    expect(report.containsKey('macro_f1'), isFalse);
    expect(report['split_description'], contains('signer independence unverified'));
  });

  test('neuroSenseModelRegistry reflects trained and bundled isl-continuous-translator-v6 metrics', () {
    final continuous = neuroSenseModelRegistry.firstWhere(
      (m) => m.modelId == 'isl-continuous-translator-v6',
    );
    expect(continuous.deploymentStatus, 'Trained & Experimental');
    expect(continuous.module, contains('Live ISL'));
    expect(continuous.limitations, contains('signer independence is unverified'));
    expect(continuous.limitations, contains('derived from English'));
    expect(continuous.assetSummary, isNot(contains('gloss WER')));
  });
}
