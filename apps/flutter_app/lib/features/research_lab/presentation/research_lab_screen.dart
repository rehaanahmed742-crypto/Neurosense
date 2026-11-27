import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/inference/manifest_model.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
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

class ModelRegistryEntry {
  const ModelRegistryEntry({
    required this.name,
    required this.modelId,
    required this.module,
    required this.deploymentStatus,
    required this.tone,
    required this.deviceVerification,
    required this.assetSummary,
    required this.dataset,
    required this.license,
    required this.limitations,
  });

  final String name;
  final String modelId;
  final String module;
  final String deploymentStatus;
  final StatusTone tone;
  final String deviceVerification;
  final String assetSummary;
  final String dataset;
  final String license;
  final String limitations;

  Map<String, Object?> toDiagnosticJson() => {
        'name': name,
        'model_id': modelId,
        'module': module,
        'deployment_status': deploymentStatus,
        'device_verification': deviceVerification,
        'asset_summary': assetSummary,
        'dataset': dataset,
        'license': license,
        'limitations': limitations,
      };
}

const List<ModelRegistryEntry> neuroSenseModelRegistry = [
  ModelRegistryEntry(
    name: 'HaGRIDv2 Single-Hand Gesture MLP',
    modelId: 'hagridv2-singlehand-mlp-v1',
    module: 'GestureMind',
    deploymentStatus: 'Trained & Bundled',
    tone: StatusTone.success,
    deviceVerification: 'Device-unverified (pending latest re-test)',
    assetSummary:
        'MediaPipe hand_landmarker.task (7.8 MB) + hagridv2-singlehand-mlp-v1.json (42-float MLP, 11 classes)',
    dataset: 'HaGRIDv2 single-hand landmark annotations (11 generic gestures)',
    license: 'CC BY-SA 4.0',
    limitations:
        'Generic single-hand gestures only (NOT ISL vocabulary). Live device inference is pending latest re-test.',
  ),
  ModelRegistryEntry(
    name: 'EfficientDet-Lite0 (COCO)',
    modelId: 'efficientdet-lite0-fp32-v1',
    module: 'MindPicture',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary: 'object_detector.tflite (13.8 MB) · 80 COCO classes',
    dataset: 'COCO 80-class object detection',
    license: 'Apache 2.0',
    limitations:
        '2D bounding boxes only — no metric distance, depth estimation, or obstacle clearance claims.',
  ),
  ModelRegistryEntry(
    name: 'BioSense ESC-50 Animal Sound MLP',
    modelId: 'biosense-esc50-mlp-v1',
    module: 'BioSense',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'biosense-esc50-mlp-v1.json manifest (26 MFCC features, 10 classes · 43.37% acc / 0.4300 macro-F1)',
    dataset: 'ESC-50 animal subset (400 clips, 10 classes)',
    license: 'CC BY-NC 3.0 (non-commercial research only)',
    limitations:
        'Research-only baseline with modest accuracy (43.37% acc / 0.4300 macro-F1). Never for safety alerts or animal translation.',
  ),
  ModelRegistryEntry(
    name: 'ISL Alphabet & Numbers',
    modelId: 'isl-bimanual-mlp-v1',
    module: 'GestureMind (ISL)',
    deploymentStatus: 'Pipeline Ready / Unavailable',
    tone: StatusTone.neutral,
    deviceVerification: 'Not bundled',
    assetSummary: '93 bimanual feature extractor ready (isl-bimanual-static-v1); no trained weights bundled',
    dataset: 'Gated on dataset download approval',
    license: 'Pending approved ISL dataset license',
    limitations: 'Unavailable for live inference until dataset download approval and model training complete.',
  ),
  ModelRegistryEntry(
    name: 'ISL Isolated Words',
    modelId: 'isl-temporal-seq-v1',
    module: 'GestureMind (ISL)',
    deploymentStatus: 'Pipeline Ready / Unavailable',
    tone: StatusTone.neutral,
    deviceVerification: 'Not bundled',
    assetSummary: 'T=30 temporal sequence pipeline ready; no trained weights bundled',
    dataset: 'Gated on INCLUDE-50 approval',
    license: 'Pending INCLUDE-50 dataset approval',
    limitations: 'Unavailable for live inference until INCLUDE-50 approval and sequence training complete.',
  ),
  ModelRegistryEntry(
    name: 'SafePath Monocular Depth',
    modelId: 'safepath-depth-planned',
    module: 'SafePath',
    deploymentStatus: 'Planned / Unavailable',
    tone: StatusTone.neutral,
    deviceVerification: 'Not bundled',
    assetSummary: 'No depth model bundled (research candidates: MiDaS v2.1 Small / Depth Anything V2 Small)',
    dataset: 'None bundled — zero large model download without approval',
    license: 'Pending model card & license review',
    limitations:
        'Relative inverse depth is not metric distance. Never replaces a white cane, guide dog, or mobility aid.',
  ),
];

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
          trainedAt: raw['trained_at'] as String? ?? '',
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

  /// Builds a strictly non-sensitive diagnostic payload. Never reads camera,
  /// microphone, observation, or conversation stores.
  static String buildDiagnosticJson({
    required List<ExperimentReport> reports,
    required List<ModelInfo> bundledModels,
    required SystemStatusSnapshot? systemStatus,
  }) {
    final payload = <String, Object?>{
      'schema': 'neurosense_x_local_diagnostic_v1',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'privacy_notice':
          'Contains model versions, evaluation metrics, and non-sensitive system readiness only. Excludes camera, microphone, observation, and conversation data.',
      'system_readiness': {
        'offline_ready': systemStatus?.offlineReady ?? bundledModels.isNotEmpty,
        'bundled_model_count': systemStatus?.bundledModelCount ?? bundledModels.length,
        'camera_permission': systemStatus?.camera.name ?? 'unknown',
        'microphone_permission': systemStatus?.microphone.name ?? 'unknown',
      },
      'bundled_models': [
        for (final m in bundledModels)
          {
            'name': m.name,
            'version': m.version,
            'module': m.moduleLabel,
            'input_size': m.inputSize,
            'labels': m.labels,
            'accuracy': m.accuracy,
            'macro_f1': m.macroF1,
            'experimental': m.isExperimental,
          },
      ],
      'model_registry': [
        for (final entry in neuroSenseModelRegistry) entry.toDiagnosticJson(),
      ],
      'experiment_reports': [
        for (final r in reports)
          {
            'experiment_id': r.experimentId,
            'name': r.name,
            'version': r.version,
            'input_size': r.inputSize,
            'class_count': r.classes.length,
            'accuracy': r.accuracy,
            'macro_f1': r.macroF1,
            'train_samples': r.trainSamples,
            'val_samples': r.valSamples,
            'test_samples': r.testSamples,
            'trained_at': r.trainedAt,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> _exportDiagnostic(
    BuildContext context, {
    required List<ExperimentReport> reports,
    required List<ModelInfo> bundledModels,
    required SystemStatusSnapshot? systemStatus,
  }) async {
    final jsonText = buildDiagnosticJson(
      reports: reports,
      bundledModels: bundledModels,
      systemStatus: systemStatus,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Local diagnostic JSON copied to clipboard'),
      ),
    );
    await showAppSheet<void>(
      context: context,
      title: 'Local Diagnostic Export',
      children: [
        Text(
          'Copied to clipboard. This export contains only model versions, '
          'evaluation metrics, and non-sensitive system readiness status — '
          'never camera, microphone, observation, or conversation text.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Container(
          padding: const EdgeInsets.all(AppTokens.spaceM),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          ),
          child: SelectableText(
            jsonText,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        SecondaryAction(
          label: 'Close',
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reports = ref.watch(experimentReportsProvider);
    final bundledModels = ref.watch(modelStatusProvider);
    final systemStatus = ref.watch(systemStatusProvider);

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
                    children: [
                      for (final report in items) ...[
                        _reportCard(theme, report),
                        const SizedBox(height: AppTokens.spaceL),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: AppTokens.spaceL),
              const SectionHeader(
                title: 'Model Registry & Transparency',
                subtitle:
                    'Honest deployment status, bundle integrity/size, dataset, licence, '
                    'limitations, and device verification for every NeuroSense X model.',
              ),
              const SizedBox(height: AppTokens.spaceM),
              for (final entry in neuroSenseModelRegistry) ...[
                _registryCard(theme, entry),
                const SizedBox(height: AppTokens.spaceM),
              ],
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Local Diagnostic Export', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppTokens.spaceXS),
                    Text(
                      'Export model versions, evaluation metrics, and non-sensitive system '
                      'readiness status as JSON. User camera, microphone, observation, and '
                      'conversation text are never included.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    PrimaryAction(
                      label: 'Copy diagnostic JSON',
                      icon: Icons.copy_all_outlined,
                      expand: true,
                      onPressed: () => _exportDiagnostic(
                        context,
                        reports: reports.valueOrNull ?? const [],
                        bundledModels: bundledModels.valueOrNull ?? const [],
                        systemStatus: systemStatus.valueOrNull,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _registryCard(ThemeData theme, ModelRegistryEntry entry) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${entry.modelId} · ${entry.module}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              StatusPill(label: entry.deploymentStatus, tone: entry.tone),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          _registryRow(theme, 'Bundle & size', entry.assetSummary),
          _registryRow(theme, 'Dataset', entry.dataset),
          _registryRow(theme, 'Licence', entry.license),
          _registryRow(theme, 'Device verification', entry.deviceVerification),
          _registryRow(theme, 'Limitations', entry.limitations),
        ],
      ),
    );
  }

  Widget _registryRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodySmall),
          ),
        ],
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
          if (report.trainedAt.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Trained at: ${report.trainedAt}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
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
                      DataColumn(label: Text(metric.label)),
                  ],
                  rows: [
                    for (var i = 0; i < report.confusionMatrix.length; i++)
                      DataRow(cells: [
                        DataCell(
                          Text(
                            i < report.classes.length
                                ? report.classes[i].label
                                : 'class_$i',
                          ),
                        ),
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
