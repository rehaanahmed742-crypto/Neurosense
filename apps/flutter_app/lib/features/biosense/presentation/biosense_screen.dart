import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart' show AppStrings;
import '../../../../core/inference/manifest_model.dart';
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
  });

  final List<String> classes;
  final double? accuracy;
  final double? macroF1;
  final int? testSamples;
  final String licenceNote;
}

Future<_BioSenseMetadata> _loadBioSenseMetadata() async {
  List<String> classes = BioSenseController.defaultSupportedClasses;
  double? accuracy;
  double? macroF1;
  int? testSamples;
  var licenceNote = 'ESC-50 (CC BY-NC 3.0 non-commercial research licence)';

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
    if (mounted) setState(() {});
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
                        onRequest: _controller.start,
                        onOpenSettings: openAppSettings,
                      ),
                    )
                  else if (status == BioSenseStatus.error)
                    AppCard(
                      child: ErrorState(
                        message: _controller.errorMessage ??
                            'Could not complete the microphone recording.',
                        onRetry: _controller.start,
                      ),
                    )
                  else
                    _statusCard(theme, status),
                  const SizedBox(height: 16),
                  if (_controller.prediction != null) ...[
                    _resultCard(theme),
                    const SizedBox(height: 16),
                  ],
                  _classesAndLimitationsCard(
                    theme,
                    classes: classes,
                    accuracy: accuracy,
                    macroF1: macroF1,
                    testSamples: testSamples,
                    licenceNote: licenceNote,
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
            'This is a possible sound-class label, not an emotion, intention, '
            'behaviour or translation claim.',
            style: theme.textTheme.bodySmall,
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
  }) {
    final accuracyLabel =
        accuracy == null ? 'loading…' : '${(accuracy * 100).toStringAsFixed(2)}%';
    final f1Label = macroF1 == null ? 'loading…' : macroF1.toStringAsFixed(4);
    final clipsLabel = testSamples == null ? 'held-out test clips' : '$testSamples test clips';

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
              for (final label in classes)
                Chip(
                  label: Text(label),
                  labelStyle: theme.textTheme.labelMedium,
                ),
            ],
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
