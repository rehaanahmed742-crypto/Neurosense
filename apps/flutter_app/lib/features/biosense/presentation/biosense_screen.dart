import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart' show AppStrings;
import '../../../../core/inference/manifest_model.dart';
import '../../../../core/inference/mlp_engine.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import 'biosense_controller.dart';

class _BioSenseMetadata {
  const _BioSenseMetadata({
    required this.classes,
    required this.accuracy,
    required this.macroF1,
    required this.testSamples,
    required this.licenceNote,
    required this.perClassF1,
  });

  final List<String> classes;
  final double? accuracy;
  final double? macroF1;
  final int? testSamples;
  final String licenceNote;
  final Map<String, double> perClassF1;
}

const Map<String, double> _defaultPerClassF1 = {
  'cat': 0.14285714285714288,
  'cow': 0.4,
  'crow': 0.47058823529411764,
  'dog': 0.42857142857142855,
  'frog': 0.4,
  'hen': 0.4210526315789474,
  'insects': 0.28571428571428575,
  'pig': 0.2857142857142857,
  'rooster': 0.8571428571428571,
  'sheep': 0.608695652173913,
};

const Map<String, String> _classCategories = {
  'cat': 'Domestic',
  'dog': 'Domestic',
  'cow': 'Livestock',
  'pig': 'Livestock',
  'sheep': 'Livestock',
  'crow': 'Birds',
  'hen': 'Birds',
  'rooster': 'Birds',
  'frog': 'Amphibian & Insect',
  'insects': 'Amphibian & Insect',
};

Future<_BioSenseMetadata> _loadBioSenseMetadata() async {
  List<String> classes = BioSenseController.defaultSupportedClasses;
  double? accuracy;
  double? macroF1;
  int? testSamples;
  var licenceNote = 'ESC-50 (CC BY-NC 3.0 non-commercial research licence)';
  final perClassF1 = Map<String, double>.from(_defaultPerClassF1);

  try {
    final manifestJson = await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    final manifest = parseManifestString(manifestJson);
    classes = manifest.labels;
    accuracy = (manifest.metrics['accuracy'] as num?)?.toDouble();
    macroF1 = (manifest.metrics['macro_f1'] as num?)?.toDouble();
  } catch (_) {}

  try {
    final reportJson = await rootBundle.loadString('assets/reports/biosense-esc50-mlp-v1.json');
    final report = jsonDecode(reportJson) as Map<String, dynamic>;
    final test = report['test'] as Map<String, dynamic>?;
    testSamples = (test?['samples'] as num?)?.toInt();
    accuracy ??= (test?['accuracy'] as num?)?.toDouble();
    macroF1 ??= (test?['macro_f1'] as num?)?.toDouble();
    final reportLabels = (test?['labels'] as List<dynamic>?)?.cast<String>();
    final reportF1 = (test?['f1'] as List<dynamic>?)
        ?.map((v) => (v as num).toDouble())
        .toList(growable: false);
    if (reportLabels != null &&
        reportF1 != null &&
        reportLabels.length == reportF1.length) {
      for (var i = 0; i < reportLabels.length; i++) {
        perClassF1[reportLabels[i]] = reportF1[i];
      }
    }
    final source = report['dataset_source'] as String?;
    if (source != null && source.contains('CC BY-NC 3.0')) {
      licenceNote = 'ESC-50 animal subset · CC BY-NC 3.0 (non-commercial research only)';
    }
  } catch (_) {}

  return _BioSenseMetadata(
    classes: classes,
    accuracy: accuracy,
    macroF1: macroF1,
    testSamples: testSamples,
    licenceNote: licenceNote,
    perClassF1: perClassF1,
  );
}

class BioSenseScreen extends ConsumerStatefulWidget {
  const BioSenseScreen({super.key, this.controller});

  final BioSenseController? controller;

  @override
  ConsumerState<BioSenseScreen> createState() => _BioSenseScreenState();
}

class _BioSenseScreenState extends ConsumerState<BioSenseScreen> {
  late final BioSenseController _controller;
  late final bool _ownsController;
  late final Future<_BioSenseMetadata> _metadataFuture;
  String _selectedCategory = 'All';
  String? _selectedClass;
  bool _acknowledgedUncertain = false;
  bool _savedCurrentResult = false;
  GesturePrediction? _lastPrediction;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? BioSenseController();
    _controller.addListener(_changed);
    _metadataFuture = _loadBioSenseMetadata();
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!identical(_controller.prediction, _lastPrediction)) {
      _lastPrediction = _controller.prediction;
      _acknowledgedUncertain = false;
      _savedCurrentResult = false;
    }
    if (mounted) setState(() {});
  }

  Future<void> _savePredictionToVisualMemory(GesturePrediction prediction) async {
    await saveConfirmedObservation(
      ref,
      objectName: prediction.label,
      relativePosition: 'BioSense audio baseline',
      confidence: prediction.confidence,
      sourceModule: 'biosense',
      category: 'Audio',
      provenance: 'user_confirmed',
      modelVersion: 'biosense-esc50-mlp-v1',
    );
    if (!mounted) return;
    setState(() => _savedCurrentResult = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Saved ${prediction.label} to VisualMemory.'),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final seconds = duration.inSeconds.clamp(0, 99);
    return '00:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;
    final modelList = ref.watch(modelStatusProvider).valueOrNull;
    final providerInfo = modelList?.where((m) => m.moduleLabel == 'BioSense').firstOrNull;

    return FutureBuilder<_BioSenseMetadata>(
      future: _metadataFuture,
      builder: (context, snapshot) {
        final metadata = snapshot.data;
        final classes = metadata?.classes ?? _controller.supportedClasses;
        final accuracy = providerInfo?.accuracy ?? metadata?.accuracy;
        final macroF1 = providerInfo?.macroF1 ?? metadata?.macroF1;
        final testSamples = metadata?.testSamples;
        final licenceNote = metadata?.licenceNote ??
            'ESC-50 animal subset · CC BY-NC 3.0 (non-commercial research only)';
        final perClassF1 = metadata?.perClassF1 ?? _defaultPerClassF1;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(
                          Icons.graphic_eq_outlined,
                          size: 30,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('BioSense', style: theme.textTheme.headlineMedium),
                            const SizedBox(height: 6),
                            const StatusPill(
                              label: 'Experimental research baseline',
                              tone: StatusTone.info,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Experimental ESC-50 animal sound classification for research only.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 20),
                  if (status == BioSenseStatus.error && _controller.errorCode == 'permission')
                    AppCard(
                      child: PermissionState(
                        title: 'Microphone permission needed',
                        message: _controller.errorMessage ??
                            'BioSense needs microphone access to record a short clip locally.',
                        onRequest: _controller.retry,
                        onOpenSettings: openAppSettings,
                      ),
                    )
                  else if (status == BioSenseStatus.error)
                    AppCard(
                      child: ErrorState(
                        message: _controller.errorMessage ??
                            'Could not complete the microphone recording.',
                        retryLabel: 'Retry',
                        onRetry: _controller.retry,
                      ),
                    )
                  else
                    _statusCard(theme, status),
                  const SizedBox(height: 16),
                  if (_controller.prediction != null) ...[
                    _resultCard(theme),
                    const SizedBox(height: 16),
                  ],
                  if (_controller.history.isNotEmpty) ...[
                    _sessionHistoryCard(theme),
                    const SizedBox(height: 16),
                  ],
                  _classesAndLimitationsCard(
                    theme,
                    classes: classes,
                    accuracy: accuracy,
                    macroF1: macroF1,
                    testSamples: testSamples,
                    licenceNote: licenceNote,
                    perClassF1: perClassF1,
                  ),
                  const SizedBox(height: 16),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Scope of this module', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 12),
                        const Text('• Records audio only after an explicit user action.'),
                        const Text('• Audio is analysed locally; the temporary WAV is deleted immediately.'),
                        const Text('• Outputs are possible sound classes with confidence scores.'),
                        const Text('• Results are kept separate from the core accessibility modules.'),
                        const SizedBox(height: 12),
                        Text(
                          'This module does not translate animal language or infer thoughts '
                          'or emotions. It is not part of the core accessibility claims.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(AppStrings.disclaimer, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _statusCard(ThemeData theme, BioSenseStatus status) {
    final label = switch (status) {
      BioSenseStatus.idle => 'Start recording',
      BioSenseStatus.starting => 'Starting…',
      BioSenseStatus.recording => 'Stop and analyse',
      BioSenseStatus.analyzing => 'Analysing…',
      BioSenseStatus.result => 'Record again',
      BioSenseStatus.error => 'Try again',
      BioSenseStatus.unsupported => 'Unavailable',
    };
    final busy = status == BioSenseStatus.starting || status == BioSenseStatus.analyzing;
    final canStop = status == BioSenseStatus.recording;
    final disabled = busy || status == BioSenseStatus.unsupported;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                canStop ? Icons.stop_circle_outlined : Icons.mic_none,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  switch (status) {
                    BioSenseStatus.idle => 'Ready to record a short animal sound',
                    BioSenseStatus.recording =>
                      'Recording… ${_formatDuration(_controller.recordingDuration)} / ${_formatDuration(_controller.maxRecordingDuration)}',
                    BioSenseStatus.analyzing => 'Analysing on this device…',
                    BioSenseStatus.result => 'Analysis complete',
                    BioSenseStatus.error => 'Microphone or analysis error',
                    BioSenseStatus.unsupported => 'Not available on this platform',
                    BioSenseStatus.starting => 'Preparing the microphone…',
                  },
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          if (status == BioSenseStatus.recording) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Record at least 0.5 s of clear sound (auto-stops at '
              '${_controller.maxRecordingDuration.inSeconds} s).',
              style: theme.textTheme.bodyMedium,
            ),
          ] else if (status == BioSenseStatus.unsupported && _controller.errorMessage != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(_controller.errorMessage!, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: AppTokens.spaceM,
            runSpacing: AppTokens.spaceS,
            children: [
              PrimaryAction(
                label: label,
                icon: canStop ? Icons.stop : Icons.mic,
                onPressed: disabled
                    ? null
                    : () => canStop ? _controller.stopAndAnalyze() : _controller.start(),
              ),
              if (_controller.prediction != null)
                SecondaryAction(
                  label: 'Clear result',
                  onPressed: _controller.reset,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultCard(ThemeData theme) {
    final prediction = _controller.prediction!;
    final canSave = !_savedCurrentResult && (!prediction.unknown || _acknowledgedUncertain);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Possible sound class', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          Text(
            prediction.unknown ? 'Uncertain — no class reported' : prediction.label,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: prediction.unknown ? theme.colorScheme.error : theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 10),
          if (prediction.unknown) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: 'Below 50% threshold',
                tone: StatusTone.warning,
              ),
            ),
            const SizedBox(height: 10),
          ],
          ConfidenceMeter(
            value: prediction.confidence,
            uncertain: prediction.unknown,
            uncertainMessage: 'Below 50% threshold — result is too uncertain to report a class.',
          ),
          const SizedBox(height: 8),
          Text(
            'Extracted ${_controller.featureCount} acoustic MFCC features.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Warning: Do not confuse prediction confidence with the 43.37% model accuracy, '
            'and never treat BioSense outputs as hazard or safety alerts.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'This is a possible sound-class label, not an emotion, intention, '
            'behaviour or translation claim.',
            style: theme.textTheme.bodySmall,
          ),
          if (prediction.unknown) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _acknowledgedUncertain,
              onChanged: _savedCurrentResult
                  ? null
                  : (checked) => setState(() => _acknowledgedUncertain = checked ?? false),
              title: const Text('Acknowledge uncertain (<50%) prediction to allow saving'),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: _savedCurrentResult ? 'Saved to VisualMemory' : 'Save to VisualMemory',
                icon: _savedCurrentResult ? Icons.check : Icons.bookmark_add_outlined,
                onPressed: canSave ? () => _savePredictionToVisualMemory(prediction) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sessionHistoryCard(ThemeData theme) {
    final entries = _controller.history;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Session history (${entries.length}/${BioSenseController.maxHistoryEntries})',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Non-audio prediction summaries for this session only; WAV audio is never retained.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.unknown ? 'Uncertain (${entry.label})' : entry.label,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    '${(entry.confidence * 100).toStringAsFixed(0)}% · '
                    '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
                    '${entry.timestamp.minute.toString().padLeft(2, '0')}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _classesAndLimitationsCard(
    ThemeData theme, {
    required List<String> classes,
    required double? accuracy,
    required double? macroF1,
    required int? testSamples,
    required String licenceNote,
    required Map<String, double> perClassF1,
  }) {
    final accuracyLabel =
        accuracy == null ? 'loading…' : '${(accuracy * 100).toStringAsFixed(2)}%';
    final f1Label = macroF1 == null ? 'loading…' : macroF1.toStringAsFixed(4);
    final clipsLabel = testSamples == null ? 'held-out test clips' : '$testSamples test clips';
    const categories = ['All', 'Domestic', 'Livestock', 'Birds', 'Amphibian & Insect'];
    final visibleClasses = _selectedCategory == 'All'
        ? classes
        : classes
            .where((cls) => _classCategories[cls] == _selectedCategory)
            .toList(growable: false);
    final selected = _selectedClass != null && classes.contains(_selectedClass)
        ? _selectedClass
        : null;
    final selectedF1 = selected != null ? perClassF1[selected] : null;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Supported ESC-50 classes & baseline limits', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            children: [
              for (final category in categories)
                ChoiceChip(
                  label: Text(category),
                  selected: _selectedCategory == category,
                  onSelected: (_) => setState(() => _selectedCategory = category),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            children: [
              for (final label in visibleClasses)
                ChoiceChip(
                  label: Text(label),
                  labelStyle: theme.textTheme.labelMedium,
                  selected: selected == label,
                  onSelected: (isSelected) => setState(() {
                    _selectedClass = isSelected ? label : null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppTokens.spaceM),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(AppTokens.radiusControl),
            ),
            child: selected == null
                ? Text(
                    'Select any class chip to inspect its held-out F1 score. '
                    'Per-class performance varies widely (for example, weak cat F1 0.14 '
                    'and insects/pig F1 0.29 vs rooster F1 0.86).',
                    style: theme.textTheme.bodySmall,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$selected · ${_classCategories[selected] ?? 'Animal sound'} · '
                        'Held-out F1 ${selectedF1?.toStringAsFixed(2) ?? 'n/a'}',
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        (selectedF1 ?? 1.0) < 0.35
                            ? 'Weak baseline class (e.g. cat F1 0.14): 26 MFCC summary features '
                                'frequently confuse quiet or short vocalisations with other classes.'
                            : 'Experimental baseline class only; accuracy depends heavily on clean '
                                'studio-like acoustics and degrades in ambient noise.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 12),
          Text(
            'Held-out baseline: $accuracyLabel accuracy · $f1Label macro-F1 ($clipsLabel).',
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            'Licence: $licenceNote.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Warning: real-world mobile microphone audio differs from 5 s ESC-50 studio clips; '
            'ambient noise and microphone gain can degrade predictions.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
