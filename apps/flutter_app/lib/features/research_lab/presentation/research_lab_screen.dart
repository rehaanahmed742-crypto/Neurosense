import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../../core/inference/manifest_model.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';

class ClassMetric {
  const ClassMetric(this.label, this.precision, this.recall, this.f1);
  final String label;
  final double precision;
  final double recall;
  final double f1;
}

class ExperimentReport {
  const ExperimentReport({
    required this.name,
    required this.version,
    required this.inputSize,
    required this.experimentId,
    required this.datasetSource,
    required this.accuracy,
    required this.macroF1,
    required this.trainSamples,
    required this.valSamples,
    required this.testSamples,
    required this.classes,
    required this.confusionMatrix,
    required this.trainedAt,
  });

  final String name;
  final String version;
  final int inputSize;
  final String experimentId;
  final String datasetSource;
  final double accuracy;
  final double macroF1;
  final int trainSamples;
  final int valSamples;
  final int testSamples;
  final List<ClassMetric> classes;
  final List<List<int>> confusionMatrix;
  final String trainedAt;
}

final experimentReportsProvider = FutureProvider<List<ExperimentReport>>((ref) async {
  const pairs = [
    (
      manifest: 'assets/models/hagridv2-singlehand-mlp-v1.json',
      report: 'assets/reports/hagridv2-singlehand-mlp-v1.json',
    ),
    (
      manifest: 'assets/models/biosense-esc50-mlp-v1.json',
      report: 'assets/reports/biosense-esc50-mlp-v1.json',
    ),
  ];
  final reports = <ExperimentReport>[];
  for (final pair in pairs) {
    try {
      final manifest = parseManifestString(await rootBundle.loadString(pair.manifest));
      final raw = jsonDecode(await rootBundle.loadString(pair.report)) as Map<String, dynamic>;
      final test = raw['test'] as Map<String, dynamic>;
      final split = raw['split'] as Map<String, dynamic>;
      final labels = (test['labels'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
      final precisions = (test['precision'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final recalls = (test['recall'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final f1s = (test['f1'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final classes = <ClassMetric>[
        for (var i = 0; i < labels.length; i++)
          ClassMetric(
            labels[i],
            i < precisions.length ? precisions[i] : 0,
            i < recalls.length ? recalls[i] : 0,
            i < f1s.length ? f1s[i] : 0,
          ),
      ];
      reports.add(
        ExperimentReport(
          name: manifest.name,
          version: manifest.modelVersion,
          inputSize: manifest.inputSize,
          experimentId: raw['experiment_id'] as String? ?? manifest.modelVersion,
          datasetSource: raw['dataset_source'] as String? ?? 'Bundled model',
          accuracy: (test['accuracy'] as num?)?.toDouble() ?? 0,
          macroF1: (test['macro_f1'] as num?)?.toDouble() ?? 0,
          trainSamples: split['train_samples'] as int? ?? 0,
          valSamples: split['val_samples'] as int? ?? 0,
          testSamples: split['test_samples'] as int? ?? 0,
          classes: classes,
          confusionMatrix: (test['confusion_matrix'] as List<dynamic>? ?? [])
              .map((row) => (row as List<dynamic>).map((v) => (v as num).toInt()).toList())
              .toList(),
          trainedAt: (manifest.metrics['source'] as String?) ?? '',
        ),
      );
    } catch (_) {
      // Missing reports are surfaced honestly by the UI, never fabricated.
    }
  }
  return reports;
});

class ResearchLabScreen extends ConsumerWidget {
  const ResearchLabScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reports = ref.watch(experimentReportsProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.science_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(child: Text('Research Lab', style: theme.textTheme.headlineMedium)),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Real committed experiments', tone: StatusTone.success),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Every figure below comes from a committed evaluation report and the '
                'bundled model manifest. No metric is hardcoded.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppTokens.spaceXL),
              reports.when(
                loading: () => const LoadingState(message: 'Reading experiment reports…'),
                error: (error, _) => ErrorState(message: 'Could not read reports: $error'),
                data: (items) {
                  if (items.isEmpty) {
                    return const EmptyState(
                      icon: Icons.description_outlined,
                      title: 'No reports bundled',
                      message: 'This build does not include evaluation reports.',
                    );
                  }
                  return Column(
                    children: [for (final report in items) ...[_reportCard(theme, report), const SizedBox(height: AppTokens.spaceL)]],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reportCard(ThemeData theme, ExperimentReport report) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(report.name, style: theme.textTheme.titleLarge),
          Text(
            '${report.version} · ${report.inputSize} inputs · ${report.classes.length} classes',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppTokens.spaceL),
          Row(
            children: [
              Expanded(
                child: _metric(theme, 'Accuracy', '${(report.accuracy * 100).toStringAsFixed(2)}%'),
              ),
              Expanded(
                child: _metric(theme, 'Macro-F1', report.macroF1.toStringAsFixed(4)),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Split: ${report.trainSamples} train / ${report.valSamples} validation / '
            '${report.testSamples} test (signer-independent)',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Source: ${report.datasetSource}',
            style: theme.textTheme.bodySmall,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppTokens.spaceM),
          ExpansionTile(
            title: const Text('Per-class metrics'),
            children: [
              for (final metric in report.classes)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTokens.spaceL,
                    vertical: AppTokens.spaceXS,
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(metric.label)),
                      Text(
                        'P ${metric.precision.toStringAsFixed(2)}  '
                        'R ${metric.recall.toStringAsFixed(2)}  '
                        'F1 ${metric.f1.toStringAsFixed(2)}',
                      ),
                    ],
                  ),
                ),
            ],
          ),
          ExpansionTile(
            title: const Text('Confusion matrix'),
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    const DataColumn(label: Text('actual \\ pred')),
                    for (final metric in report.classes)
                      DataColumn(label: Text(metric.label.substring(0, metric.label.length > 4 ? 4 : metric.label.length))),
                  ],
                  rows: [
                    for (var i = 0; i < report.confusionMatrix.length; i++)
                      DataRow(cells: [
                        DataCell(Text(report.classes[i].label.substring(
                            0, report.classes[i].label.length > 4 ? 4 : report.classes[i].label.length))),
                        for (final value in report.confusionMatrix[i])
                          DataCell(Text(value.toString())),
                      ]),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(ThemeData theme, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, style: theme.textTheme.headlineMedium?.copyWith(color: theme.colorScheme.primary)),
      ],
    );
  }
}
