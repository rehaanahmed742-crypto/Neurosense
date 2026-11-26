import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_strings.dart' show AppStrings;
import '../../../../shared/widgets/app_shell.dart';
import 'biosense_controller.dart';

class BioSenseScreen extends ConsumerStatefulWidget {
  const BioSenseScreen({super.key});

  @override
  ConsumerState<BioSenseScreen> createState() => _BioSenseScreenState();
}

class _BioSenseScreenState extends ConsumerState<BioSenseScreen> {
  late final BioSenseController _controller;

  @override
  void initState() {
    super.initState();
    _controller = BioSenseController();
    _controller.addListener(_changed);
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;

    return AppShell(
      selectedIndex: 6,
      child: Scaffold(
        body: SingleChildScrollView(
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
                        child: Icon(Icons.graphic_eq_outlined, size: 30, color: theme.colorScheme.primary),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: Text('BioSense', style: theme.textTheme.headlineMedium)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Experimental animal sound classification for research.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 20),
                  _statusCard(theme, status),
                  const SizedBox(height: 16),
                  if (_controller.prediction != null) _resultCard(theme),
                  if (_controller.errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          _controller.errorMessage!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Scope of this module', style: theme.textTheme.titleLarge),
                          const SizedBox(height: 12),
                          const Text('• Records audio only after an explicit user action.'),
                          const Text('• Audio is analysed locally; the recording is deleted immediately.'),
                          const Text('• Outputs are possible sound classes with confidence scores.'),
                          const Text('• Results are kept separate from the accessibility modules.'),
                          const SizedBox(height: 12),
                          Text(
                            'This module does not translate animal language or infer thoughts '
                            'or emotions. It is not part of the core accessibility claims.',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(AppStrings.disclaimer, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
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
                      BioSenseStatus.recording => 'Recording… microphone is active',
                      BioSenseStatus.analyzing => 'Analysing on this device',
                      BioSenseStatus.result => 'Analysis complete',
                      BioSenseStatus.error => 'Microphone or analysis error',
                      BioSenseStatus.unsupported => 'Not available on this platform',
                      BioSenseStatus.starting => 'Preparing the microphone',
                    },
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: disabled
                  ? null
                  : () => canStop ? _controller.stopAndAnalyze() : _controller.start(),
              icon: Icon(canStop ? Icons.stop : Icons.mic),
              label: Text(label),
            ),
            if (_controller.prediction != null)
              TextButton(
                onPressed: _controller.reset,
                child: const Text('Clear result'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _resultCard(ThemeData theme) {
    final prediction = _controller.prediction!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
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
            LinearProgressIndicator(
              value: prediction.confidence,
              minHeight: 10,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 8),
            Text(
              'Confidence ${(prediction.confidence * 100).toStringAsFixed(1)}% '
              'from ${_controller.featureCount} acoustic features.',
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
      ),
    );
  }
}
