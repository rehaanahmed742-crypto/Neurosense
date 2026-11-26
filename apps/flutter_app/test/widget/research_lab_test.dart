import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/research_lab/presentation/research_lab_screen.dart';

ExperimentReport fakeReport() => const ExperimentReport(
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
      classes: [
        ClassMetric('a', 0.5, 0.5, 0.5),
        ClassMetric('b', 0.4, 0.4, 0.4),
      ],
      confusionMatrix: [
        [4, 1],
        [1, 4],
      ],
      trainedAt: 'Test',
    );

void main() {
  testWidgets('Research Lab displays only provider-supplied real metrics', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        experimentReportsProvider.overrideWith((ref) async => [fakeReport()]),
      ],
      child: const MaterialApp(
        home: Scaffold(body: ResearchLabScreen()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Research Lab'), findsOneWidget);
    expect(find.text('test-model'), findsOneWidget);
    expect(find.text('50.00%'), findsOneWidget);
    expect(find.text('0.4000'), findsOneWidget);
  });
}
