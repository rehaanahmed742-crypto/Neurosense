import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart';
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
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../domain/audio_events.dart';
import '../domain/biosense_entity.dart';
import '../domain/multimodal_fusion.dart';
import '../domain/sound_radar.dart';
import '../domain/voice_activity_detector.dart';
import 'biosense_controller.dart';
import 'biosense_overlay_painter.dart';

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
    final manifestJson =
        await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    final manifest = parseManifestString(manifestJson);
    classes = manifest.labels;
    accuracy = (manifest.metrics['accuracy'] as num?)?.toDouble();
    macroF1 = (manifest.metrics['macro_f1'] as num?)?.toDouble();
  } catch (_) {}

  try {
    final reportJson =
        await rootBundle.loadString('assets/reports/biosense-esc50-mlp-v1.json');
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
      licenceNote =
          'ESC-50 animal subset · CC BY-NC 3.0 (non-commercial research only)';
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

  Future<void> _copySummary(String summaryText) async {
    await Clipboard.setData(ClipboardData(text: summaryText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Environment summary copied to clipboard.'),
      ),
    );
  }

  Future<void> _openSaveObservationSheet(
    BuildContext context,
    FusedBioSenseState fused,
  ) async {
    final visibleEntities = fused.entities
        .where((e) => e.visibilityStatus == BioSenseVisibilityStatus.visible)
        .toList();

    final String defaultObjectName;
    if (visibleEntities.isNotEmpty) {
      final classes = visibleEntities.map((e) => e.displayClass).toSet().toList();
      defaultObjectName = classes.join(', ');
    } else if (fused.audioResult?.topPrediction != null &&
        !(fused.audioResult?.isUncertain ?? true)) {
      defaultObjectName = fused.audioResult!.topPrediction!.label;
    } else {
      defaultObjectName = 'BioSense observation';
    }

    final String defaultPosition;
    if (visibleEntities.isNotEmpty) {
      final positions = visibleEntities
          .map((e) => e.horizontalPosition)
          .where((p) => p != 'unknown')
          .toSet()
          .toList();
      defaultPosition = positions.isEmpty
          ? '${fused.mode.label} frame'
          : positions.join(', ');
    } else {
      defaultPosition = '${fused.mode.label} summary';
    }

    final double defaultConfidence;
    if (visibleEntities.isNotEmpty) {
      defaultConfidence = visibleEntities
              .map((e) => e.confidence)
              .reduce((a, b) => a + b) /
          visibleEntities.length;
    } else if (fused.audioResult?.topPrediction != null) {
      defaultConfidence = fused.audioResult!.topPrediction!.confidence;
    } else {
      defaultConfidence = 0.5;
    }

    final String defaultCategory;
    if (fused.mode == BioSenseOperatingMode.audioScan) {
      defaultCategory = 'Audio';
    } else if (visibleEntities.isNotEmpty) {
      defaultCategory = 'Vision';
    } else {
      defaultCategory = 'Environment';
    }

    return showAppSheet<void>(
      context: context,
      title: 'Save observation to VisualMemory',
      children: [
        _SaveObservationSheetBody(
          defaultObjectName: defaultObjectName,
          defaultPosition: defaultPosition,
          defaultNotes: fused.summaryText,
          defaultConfidence: defaultConfidence,
          defaultCategory: defaultCategory,
          modelVersion: fused.mode == BioSenseOperatingMode.audioScan
              ? Esc50AudioEventClassifier.defaultModelVersion
              : BioSenseVisualCatalog.detectorModelVersion,
          onSave: (label, position, notes) async {
            await saveConfirmedObservation(
              ref,
              objectName: label,
              relativePosition: position,
              confidence: defaultConfidence,
              sourceModule: 'biosense',
              category: defaultCategory,
              provenance: 'user_confirmed',
              note: notes,
              modelVersion: fused.mode == BioSenseOperatingMode.audioScan
                  ? Esc50AudioEventClassifier.defaultModelVersion
                  : BioSenseVisualCatalog.detectorModelVersion,
            );
            if (!context.mounted) return;
            Navigator.of(context).pop();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Saved "$label" to VisualMemory.'),
              ),
            );
          },
        ),
      ],
    );
  }

  Future<void> _showSupportedClassesSheet(
    BuildContext context,
    List<String> audioClasses,
    Map<String, double> perClassF1,
  ) {
    final theme = Theme.of(context);
    return showAppSheet<void>(
      context: context,
      title: 'Supported BioSense classes',
      children: [
        Text('Visual classes (EfficientDet-Lite0 COCO)', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceS),
        Wrap(
          spacing: AppTokens.spaceXS,
          runSpacing: AppTokens.spaceXS,
          children: [
            const StatusPill(label: BioSenseVisualCatalog.personClass, tone: StatusTone.info),
            for (final animal in BioSenseVisualCatalog.supportedAnimalClasses)
              StatusPill(label: animal, tone: StatusTone.success),
          ],
        ),
        const SizedBox(height: AppTokens.spaceL),
        Text('Audio classes (ESC-50 animal subset)', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceS),
        for (final cls in audioClasses)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
            child: Text(
              '• $cls (${_classCategories[cls] ?? 'Animal'}) — held-out F1 ${(perClassF1[cls] ?? 0).toStringAsFixed(2)}',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        const SizedBox(height: AppTokens.spaceL),
        SecondaryAction(
          label: 'Close',
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Future<void> _showModelInfoSheet(
    BuildContext context, {
    required double? accuracy,
    required double? macroF1,
    required int? testSamples,
    required String licenceNote,
  }) {
    final theme = Theme.of(context);
    final accText = accuracy == null ? '43.37%' : '${(accuracy * 100).toStringAsFixed(2)}%';
    final f1Text = macroF1 == null ? '0.4300' : macroF1.toStringAsFixed(4);
    final sampleText = testSamples == null ? '83' : '$testSamples';

    return showAppSheet<void>(
      context: context,
      title: 'BioSense model information',
      children: [
        Text('Vision detector', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXS),
        Text(
          'EfficientDet-Lite0 (${BioSenseVisualCatalog.detectorModelVersion}) — '
          'filters COCO classes to 11 living beings (person + 10 animals). '
          '2D image-space boxes only; never estimates metric distance or identity.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Text('Pose estimation', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXS),
        Text(
          'MediaPipe Pose Landmarker Lite (pose-landmarker-lite-fp16-v1, 5.5 MiB, Apache 2.0) '
          'is bundled for coarse standing/sitting/other posture on Android.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Text('Audio classifier & VAD', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXS),
        Text(
          '${AudioModelResearchCatalog.esc50MlpV1.displayName} '
          '($accText accuracy, $f1Text macro-F1 on $sampleText clips, $licenceNote). '
          'Voice activity detection uses pure-Dart DSP energy/band-ratio only and '
          'never identifies or counts speakers.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Text('Bundled AudioSet multi-label classifier', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXS),
        Text(
          '${AudioModelResearchCatalog.yamnetAudioSet.displayName} — '
          '${AudioModelResearchCatalog.yamnetAudioSet.statusNote}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: AppTokens.spaceL),
        SecondaryAction(
          label: 'Close',
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  String _formatDuration(Duration duration) {
    final seconds = duration.inSeconds.clamp(0, 99);
    return '00:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    final status = _controller.status;
    final mode = _controller.mode;
    final fused = _controller.fusedState;
    final modelList = ref.watch(modelStatusProvider).valueOrNull;
    final providerInfo =
        modelList?.where((m) => m.moduleLabel == 'BioSense').firstOrNull;
    final speechRate =
        ref.watch(settingsProvider).valueOrNull?.speechRate;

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

        final showVisionPanels = mode != BioSenseOperatingMode.audioScan;
        final showAudioPanels = mode == BioSenseOperatingMode.audioScan ||
            mode == BioSenseOperatingMode.multimodal;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppTokens.gutterDesktop,
            AppTokens.spaceXL,
            AppTokens.gutterDesktop,
            AppTokens.spaceXXXL,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_controller.activeRadarAlert != null) ...[
                    _SoundRadarBanner(
                      alert: _controller.activeRadarAlert!,
                      onDismiss: _controller.dismissRadarAlert,
                    ),
                    const SizedBox(height: AppTokens.spaceL),
                  ],
                  _headerSection(
                    theme,
                    tokens,
                    classes: classes,
                    accuracy: accuracy,
                    macroF1: macroF1,
                    testSamples: testSamples,
                    licenceNote: licenceNote,
                    perClassF1: perClassF1,
                  ),
                  const SizedBox(height: AppTokens.spaceL),
                  if (status == BioSenseStatus.error &&
                      _controller.errorCode == 'permission')
                    AppCard(
                      child: PermissionState(
                        title: mode == BioSenseOperatingMode.audioScan ||
                                (_controller.errorMessage
                                        ?.toLowerCase()
                                        .contains('microphone') ??
                                    false)
                            ? 'Microphone permission needed'
                            : 'Camera permission needed',
                        message: _controller.errorMessage ??
                            'BioSense needs sensor access to process local signals.',
                        onRequest: _controller.retry,
                        onOpenSettings: openAppSettings,
                      ),
                    )
                  else if (status == BioSenseStatus.error)
                    AppCard(
                      child: ErrorState(
                        message: _controller.errorMessage ??
                            'Could not complete the BioSense operation.',
                        retryLabel: 'Retry',
                        onRetry: _controller.retry,
                      ),
                    )
                  else
                    _controlsCard(theme, tokens, status, mode),
                  const SizedBox(height: AppTokens.spaceL),
                  _environmentSummaryCard(
                    theme,
                    tokens,
                    fused: fused,
                    speechRate: speechRate,
                  ),
                  if (showVisionPanels) ...[
                    const SizedBox(height: AppTokens.spaceL),
                    _livePerceptionCard(theme, tokens, mode),
                    const SizedBox(height: AppTokens.spaceL),
                    _countingDashboardCard(theme, tokens),
                    const SizedBox(height: AppTokens.spaceL),
                    _entityListCard(theme, tokens),
                  ],
                  if (showAudioPanels) ...[
                    const SizedBox(height: AppTokens.spaceL),
                    _soundRadarCard(theme, tokens),
                    const SizedBox(height: AppTokens.spaceL),
                    _audioAnalysisPanel(theme, tokens),
                  ],
                  if (_controller.prediction != null) ...[
                    const SizedBox(height: AppTokens.spaceL),
                    _resultCard(theme),
                  ],
                  if (_controller.history.isNotEmpty) ...[
                    const SizedBox(height: AppTokens.spaceL),
                    _sessionHistoryCard(theme),
                  ],
                  if (mode == BioSenseOperatingMode.audioScan) ...[
                    const SizedBox(height: AppTokens.spaceL),
                    _classesAndLimitationsCard(
                      theme,
                      classes: classes,
                      accuracy: accuracy,
                      macroF1: macroF1,
                      testSamples: testSamples,
                      licenceNote: licenceNote,
                      perClassF1: perClassF1,
                    ),
                  ],
                  const SizedBox(height: AppTokens.spaceL),
                  _scopeCard(theme),
                  const SizedBox(height: AppTokens.spaceL),
                  Text(AppStrings.disclaimer, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _headerSection(
    ThemeData theme,
    AppColorTokens tokens, {
    required List<String> classes,
    required double? accuracy,
    required double? macroF1,
    required int? testSamples,
    required String licenceNote,
    required Map<String, double> perClassF1,
  }) {
    final moduleTint =
        AppTokens.moduleAccent('/biosense', dark: tokens.isDark);
    final (sensorLabel, sensorTone) = _sensorStatusPill();

    return AppCard(
      accentColor: moduleTint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(AppTokens.spaceM),
                decoration: BoxDecoration(
                  color: moduleTint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppTokens.radiusCard),
                ),
                child: Icon(
                  Icons.sensors,
                  size: 30,
                  color: moduleTint,
                ),
              ),
              const SizedBox(width: AppTokens.spaceL),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BioSense', style: theme.textTheme.headlineMedium),
                    const SizedBox(height: AppTokens.spaceS),
                    Wrap(
                      spacing: AppTokens.spaceS,
                      runSpacing: AppTokens.spaceS,
                      children: [
                        const StatusPill(
                          label: 'Experimental research baseline',
                          tone: StatusTone.info,
                        ),
                        StatusPill(label: sensorLabel, tone: sensorTone),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'On-device living-being detection, tracking, voice activity, and experimental animal sound classification.',
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: AppTokens.spaceL),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              for (final m in BioSenseOperatingMode.values)
                ChoiceChip(
                  avatar: Icon(_modeIcon(m), size: 18),
                  label: Text(m.label),
                  selected: _controller.mode == m,
                  onSelected: (_) => _controller.setMode(m),
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: 'Supported classes',
                icon: Icons.category_outlined,
                onPressed: () =>
                    _showSupportedClassesSheet(context, classes, perClassF1),
              ),
              SecondaryAction(
                label: 'Model info',
                icon: Icons.info_outline,
                onPressed: () => _showModelInfoSheet(
                  context,
                  accuracy: accuracy,
                  macroF1: macroF1,
                  testSamples: testSamples,
                  licenceNote: licenceNote,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  (String, StatusTone) _sensorStatusPill() {
    if (_controller.isCameraStreaming && _controller.isAudioRecording) {
      return ('Camera + Mic Active', StatusTone.success);
    }
    if (_controller.isCameraStreaming) {
      return ('Camera Active', StatusTone.success);
    }
    if (_controller.soundRadarEnabled) {
      return ('Sound Radar Active', StatusTone.success);
    }
    if (_controller.isAudioRecording) {
      return ('Mic Recording', StatusTone.warning);
    }
    if (_controller.isPaused) {
      return ('Paused', StatusTone.neutral);
    }
    if (_controller.status == BioSenseStatus.unsupported) {
      return ('Unsupported', StatusTone.warning);
    }
    return ('Ready', StatusTone.neutral);
  }

  IconData _modeIcon(BioSenseOperatingMode mode) {
    return switch (mode) {
      BioSenseOperatingMode.liveVision => Icons.videocam_outlined,
      BioSenseOperatingMode.audioScan => Icons.graphic_eq_outlined,
      BioSenseOperatingMode.multimodal => Icons.hub_outlined,
      BioSenseOperatingMode.snapshot => Icons.camera_alt_outlined,
    };
  }

  Widget _controlsCard(
    ThemeData theme,
    AppColorTokens tokens,
    BioSenseStatus status,
    BioSenseOperatingMode mode,
  ) {
    final busy = status == BioSenseStatus.starting ||
        status == BioSenseStatus.analyzing ||
        _controller.isAudioAnalyzing;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mode == BioSenseOperatingMode.audioScan)
            ..._audioScanControls(theme, status, busy)
          else if (mode == BioSenseOperatingMode.liveVision)
            ..._liveVisionControls(theme, status, busy)
          else if (mode == BioSenseOperatingMode.multimodal)
            ..._multimodalControls(theme, status, busy)
          else
            ..._snapshotControls(theme, status, busy),
          const Divider(height: AppTokens.spaceXL),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-announce environment'),
            subtitle: const Text(
              'Speaks brief scene changes after cooldown; never speaks unvalidated danger warnings.',
            ),
            value: _controller.autoAnnounceEnabled,
            onChanged: (value) => _controller.toggleVoiceFeedback(value),
          ),
          if (_controller.autoAnnounceEnabled) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text('Announcement interval', style: theme.textTheme.labelMedium),
            const SizedBox(height: AppTokens.spaceXS),
            Wrap(
              spacing: AppTokens.spaceS,
              runSpacing: AppTokens.spaceXS,
              children: [
                for (final sec in const [2, 4, 8])
                  ChoiceChip(
                    label: Text('${sec}s'),
                    selected: _controller.announcementCooldown.inSeconds == sec,
                    onSelected: (_) => _controller
                        .setAnnouncementCooldown(Duration(seconds: sec)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _audioScanControls(
    ThemeData theme,
    BioSenseStatus status,
    bool busy,
  ) {
    final canStop = status == BioSenseStatus.recording;
    final disabled = busy || status == BioSenseStatus.unsupported;
    final label = switch (status) {
      BioSenseStatus.idle => 'Start recording',
      BioSenseStatus.starting => 'Starting…',
      BioSenseStatus.recording => 'Stop and analyse',
      BioSenseStatus.analyzing => 'Analysing…',
      BioSenseStatus.result => 'Record again',
      BioSenseStatus.error => 'Try again',
      BioSenseStatus.unsupported => 'Unavailable',
      BioSenseStatus.paused => 'Start recording',
    };

    return [
      Row(
        children: [
          Icon(
            canStop ? Icons.stop_circle_outlined : Icons.mic_none,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: AppTokens.spaceM),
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
                BioSenseStatus.paused => 'Recording paused',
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
      ] else if (status == BioSenseStatus.unsupported &&
          _controller.errorMessage != null) ...[
        const SizedBox(height: AppTokens.spaceS),
        Text(_controller.errorMessage!, style: theme.textTheme.bodyMedium),
      ],
      const SizedBox(height: AppTokens.spaceL),
      Wrap(
        spacing: AppTokens.spaceM,
        runSpacing: AppTokens.spaceS,
        children: [
          PrimaryAction(
            label: label,
            icon: canStop ? Icons.stop : Icons.mic,
            onPressed: disabled
                ? null
                : () => canStop
                    ? _controller.stopAndAnalyze()
                    : _controller.start(),
          ),
          if (_controller.prediction != null)
            SecondaryAction(
              label: 'Clear result',
              onPressed: _controller.reset,
            ),
        ],
      ),
    ];
  }

  List<Widget> _liveVisionControls(
    ThemeData theme,
    BioSenseStatus status,
    bool busy,
  ) {
    final streaming = _controller.isCameraStreaming;
    final paused = _controller.isPaused;
    return [
      Text(
        streaming
            ? 'Live vision tracking active'
            : paused
                ? 'Live vision paused'
                : 'Ready for live vision',
        style: theme.textTheme.titleLarge,
      ),
      if (status == BioSenseStatus.unsupported &&
          _controller.errorMessage != null) ...[
        const SizedBox(height: AppTokens.spaceS),
        Text(_controller.errorMessage!, style: theme.textTheme.bodyMedium),
      ],
      const SizedBox(height: AppTokens.spaceL),
      Wrap(
        spacing: AppTokens.spaceM,
        runSpacing: AppTokens.spaceS,
        children: [
          if (!streaming && !paused)
            PrimaryAction(
              label: busy ? 'Starting…' : 'Start live vision',
              icon: Icons.play_arrow,
              onPressed: busy ? null : _controller.start,
            )
          else if (paused)
            PrimaryAction(
              label: 'Resume',
              icon: Icons.play_arrow,
              onPressed: _controller.resumeVision,
            )
          else
            PrimaryAction(
              label: 'Stop',
              icon: Icons.stop,
              onPressed: _controller.stop,
            ),
          if (streaming)
            SecondaryAction(
              label: 'Pause',
              icon: Icons.pause,
              onPressed: _controller.pauseVision,
            ),
          if (paused)
            SecondaryAction(
              label: 'Stop',
              icon: Icons.stop,
              onPressed: _controller.stop,
            ),
          SecondaryAction(
            label: 'Clear results',
            icon: Icons.cleaning_services_outlined,
            onPressed: _controller.clearResults,
          ),
        ],
      ),
    ];
  }

  List<Widget> _multimodalControls(
    ThemeData theme,
    BioSenseStatus status,
    bool busy,
  ) {
    final streaming = _controller.isCameraStreaming;
    final paused = _controller.isPaused;
    final audioRec = _controller.isAudioRecording;
    final audioBusy = _controller.isAudioAnalyzing;

    return [
      Text(
        streaming
            ? 'Multimodal perception active'
            : paused
                ? 'Multimodal vision paused'
                : 'Ready for multimodal scan',
        style: theme.textTheme.titleLarge,
      ),
      const SizedBox(height: AppTokens.spaceXS),
      Text(
        'Combines live visual tracking with an optional on-demand audio scan window. '
        'Audio evidence expires automatically after 8 seconds.',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: AppTokens.spaceL),
      Wrap(
        spacing: AppTokens.spaceM,
        runSpacing: AppTokens.spaceS,
        children: [
          if (!streaming && !paused)
            PrimaryAction(
              label: busy ? 'Starting…' : 'Start multimodal',
              icon: Icons.hub_outlined,
              onPressed: busy ? null : _controller.start,
            )
          else if (paused)
            PrimaryAction(
              label: 'Resume',
              icon: Icons.play_arrow,
              onPressed: _controller.resumeVision,
            )
          else
            PrimaryAction(
              label: 'Stop',
              icon: Icons.stop,
              onPressed: _controller.stop,
            ),
          if (streaming)
            SecondaryAction(
              label: 'Pause',
              icon: Icons.pause,
              onPressed: _controller.pauseVision,
            ),
          SecondaryAction(
            label: audioRec
                ? 'Stop & analyse audio'
                : audioBusy
                    ? 'Analysing audio…'
                    : 'Scan audio window',
            icon: audioRec ? Icons.stop : Icons.mic,
            onPressed: audioBusy
                ? null
                : () => audioRec
                    ? _controller.stopAndAnalyze()
                    : _controller.scanAudioWindow(),
          ),
          SecondaryAction(
            label: 'Clear results',
            icon: Icons.cleaning_services_outlined,
            onPressed: _controller.clearResults,
          ),
        ],
      ),
    ];
  }

  List<Widget> _snapshotControls(
    ThemeData theme,
    BioSenseStatus status,
    bool busy,
  ) {
    return [
      Text(
        status == BioSenseStatus.analyzing
            ? 'Analysing snapshot…'
            : _controller.snapshotImagePath != null
                ? 'Snapshot captured'
                : 'Ready to capture snapshot',
        style: theme.textTheme.titleLarge,
      ),
      const SizedBox(height: AppTokens.spaceL),
      Wrap(
        spacing: AppTokens.spaceM,
        runSpacing: AppTokens.spaceS,
        children: [
          PrimaryAction(
            label: busy ? 'Capturing…' : 'Capture snapshot',
            icon: Icons.camera_alt_outlined,
            onPressed: busy ? null : _controller.captureSnapshot,
          ),
          if (_controller.isCameraReady)
            SecondaryAction(
              label: 'Stop camera',
              icon: Icons.stop,
              onPressed: _controller.stop,
            ),
          SecondaryAction(
            label: 'Clear results',
            icon: Icons.cleaning_services_outlined,
            onPressed: _controller.clearResults,
          ),
        ],
      ),
    ];
  }

  Widget _livePerceptionCard(
    ThemeData theme,
    AppColorTokens tokens,
    BioSenseOperatingMode mode,
  ) {
    final cam = _controller.previewController;
    final snapshotPath = _controller.snapshotImagePath;
    final imageSize = _controller.frameSize ?? const Size(640, 480);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  mode == BioSenseOperatingMode.snapshot
                      ? 'Snapshot preview'
                      : 'Live perception',
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bounding boxes'),
            value: _controller.showBoundingBoxes,
            onChanged: (value) => _controller.toggleBoundingBoxes(value),
          ),
          const SizedBox(height: AppTokens.spaceS),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTokens.radiusControl),
            child: Container(
              color: tokens.raised,
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 220, maxHeight: 420),
              child: AspectRatio(
                aspectRatio:
                    imageSize.width > 0 && imageSize.height > 0
                        ? imageSize.width / imageSize.height
                        : 4 / 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (mode == BioSenseOperatingMode.snapshot &&
                        snapshotPath != null)
                      Image.file(
                        File(snapshotPath),
                        fit: BoxFit.fill,
                        errorBuilder: (_, __, ___) => Center(
                          child: Text(
                            'Snapshot image preview',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      )
                    else if (cam is CameraController && cam.value.isInitialized)
                      RepaintBoundary(child: CameraPreview(cam))
                    else
                      Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(AppTokens.spaceL),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.videocam_outlined,
                                  size: 36, color: tokens.muted),
                              const SizedBox(height: AppTokens.spaceS),
                              Text(
                                mode == BioSenseOperatingMode.snapshot
                                    ? 'Tap Capture snapshot to analyse a single frame.'
                                    : 'Camera preview inactive — start live vision to begin.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium
                                    ?.copyWith(color: tokens.muted),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_controller.showBoundingBoxes &&
                        _controller.entities.isNotEmpty)
                      CustomPaint(
                        key: const ValueKey('biosense_overlay_painter'),
                        painter: BioSenseOverlayPainter(
                          entities: _controller.entities,
                          imageSize: imageSize,
                          mirror: _controller.frameMirrored,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            '2D visual bounding boxes only (no distance estimation or face recognition).',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ],
      ),
    );
  }

  Widget _countingDashboardCard(ThemeData theme, AppColorTokens tokens) {
    final counts = _controller.counts;
    final animalEntries = counts.animalCategoryCounts.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Live entity counts', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceXL,
            runSpacing: AppTokens.spaceM,
            children: [
              MetricText(
                label: 'Visible people',
                value: '${counts.visiblePeople}',
              ),
              MetricText(
                label: 'Visible animals',
                value: '${counts.visibleAnimals}',
              ),
              MetricText(
                label: 'Total visible',
                value: '${counts.totalVisibleEntities}',
              ),
              MetricText(
                label: 'Active tracks',
                value: '${counts.activeTrackCount}',
              ),
            ],
          ),
          if (animalEntries.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceM),
            Wrap(
              spacing: AppTokens.spaceS,
              runSpacing: AppTokens.spaceS,
              children: [
                for (final entry in animalEntries)
                  StatusPill(
                    label: '${_capitalize(entry.key)}: ${entry.value}',
                    tone: StatusTone.success,
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Visible counts reflect entities in the current frame; active tracks '
            '(${counts.activeTrackCount}) include briefly occluded tracks, and '
            'session tracks (${counts.sessionTracksCreated}) are temporary IDs '
            'only—not unique real-world individuals.',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ],
      ),
    );
  }

  Widget _entityListCard(ThemeData theme, AppColorTokens tokens) {
    final entities = _controller.entities;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Tracked entities', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          if (entities.isEmpty)
            Text(
              'No living-being entities currently tracked.',
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
            )
          else
            for (final entity in entities) _entityTile(theme, tokens, entity),
        ],
      ),
    );
  }

  Widget _entityTile(
    ThemeData theme,
    AppColorTokens tokens,
    BioSenseEntity entity,
  ) {
    final (visLabel, visTone) = switch (entity.visibilityStatus) {
      BioSenseVisibilityStatus.visible => ('Visible', StatusTone.success),
      BioSenseVisibilityStatus.occluded => ('Occluded', StatusTone.warning),
      BioSenseVisibilityStatus.expired => ('Expired', StatusTone.neutral),
    };

    return Card(
      margin: const EdgeInsets.only(top: AppTokens.spaceS),
      color: tokens.raised,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(
          entity.category == BioSenseCategory.person
              ? Icons.person_outline
              : Icons.pets_outlined,
          color: entity.category == BioSenseCategory.person
              ? tokens.accent
              : tokens.accentAlt,
        ),
        title: Text(
          entity.trackId,
          style: theme.textTheme.titleMedium,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${entity.displayClass} · ${entity.horizontalPosition} · ${entity.motionStatus.label} · ${(entity.confidence * 100).round()}%',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceXS),
            StatusPill(label: visLabel, tone: visTone),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppTokens.spaceL,
          0,
          AppTokens.spaceL,
          AppTokens.spaceL,
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Class: ${entity.displayClass}',
                    style: theme.textTheme.bodyMedium),
                Text('Horizontal position: ${entity.horizontalPosition}',
                    style: theme.textTheme.bodyMedium),
                Text(
                  'Motion: ${entity.motionStatus.label} (${entity.motionDirection.label})',
                  style: theme.textTheme.bodyMedium,
                ),
                Text('Posture: ${entity.posture.label}',
                    style: theme.textTheme.bodyMedium),
                Text(
                  'Confidence: ${(entity.confidence * 100).toStringAsFixed(1)}%',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: AppTokens.spaceXS),
                Text(
                  'Uncertainty: camera motion is not separated from object motion. '
                  '${entity.partialVisibility ? 'Partially visible near frame edge. ' : ''}'
                  '${entity.posture == BioSensePosture.unknown ? 'Posture unavailable for this detection.' : 'Coarse posture from pose landmarks.'}',
                  style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _soundRadarCard(ThemeData theme, AppColorTokens tokens) {
    final active = _controller.soundRadarEnabled;
    final history = _controller.radarAlertsHistory;
    const monitoredLabels = [
      'Doorbell',
      'Knock',
      'Fire/Smoke Alarm',
      'Siren',
      'Car Horn',
      'Baby Cry',
      'Dog Bark',
      'Glass Break',
      'Phone Ring',
    ];

    return AppCard(
      accentColor: active ? tokens.warning : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Deaf Sound Radar', style: theme.textTheme.titleLarge),
              StatusPill(
                label: active ? 'Monitoring' : 'Off',
                tone: active ? StatusTone.success : StatusTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            'Live on-device environmental alert monitor using yamnet.tflite '
            '(~1.0 s windows). Triggers flashing visual alerts and hardware vibration.',
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            children: [
              for (final item in monitoredLabels)
                StatusPill(label: item, tone: StatusTone.neutral),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              PrimaryAction(
                label: active ? 'Stop Sound Radar' : 'Start Sound Radar',
                icon: active
                    ? Icons.notifications_off_outlined
                    : Icons.sensors,
                onPressed: _controller.toggleSoundRadar,
              ),
              if (_controller.activeRadarAlert != null)
                SecondaryAction(
                  label: 'Dismiss active alert',
                  icon: Icons.close,
                  onPressed: _controller.dismissRadarAlert,
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          Text(
            'Recent radar alerts (${history.length}/${BioSenseController.maxRadarHistoryEntries})',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppTokens.spaceS),
          if (history.isEmpty)
            Text(
              'No critical sounds detected in this session.',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            )
          else
            for (final entry in history.take(6))
              Padding(
                padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
                child: Row(
                  children: [
                    Icon(
                      entry.isHighUrgency
                          ? Icons.warning_amber_rounded
                          : Icons.notifications_active_outlined,
                      size: 18,
                      color: entry.isHighUrgency
                          ? tokens.negative
                          : tokens.warning,
                    ),
                    const SizedBox(width: AppTokens.spaceS),
                    Expanded(
                      child: Text(
                        '${entry.headline} (${entry.matchedLabel})',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    Text(
                      '${(entry.score * 100).round()}% · ${_formatAlertTime(entry.timestamp)}',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: tokens.muted),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  String _formatAlertTime(DateTime ts) {
    final h = ts.hour.toString().padLeft(2, '0');
    final m = ts.minute.toString().padLeft(2, '0');
    final s = ts.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Widget _audioAnalysisPanel(ThemeData theme, AppColorTokens tokens) {
    final diag = _controller.audioDiagnostics;
    final vad = _controller.voiceActivity;
    final activeVad = _controller.fusedState.voiceActivity ?? vad;
    final rmsNormalized = diag == null
        ? 0.0
        : ((diag.rmsDb + 60.0) / 60.0).clamp(0.0, 1.0);

    final (vadLabel, vadTone) = switch (activeVad?.status) {
      VoiceActivityStatus.speechDetected => ('Speech detected', StatusTone.info),
      VoiceActivityStatus.noSpeech => ('No speech', StatusTone.neutral),
      VoiceActivityStatus.uncertain => ('Uncertain', StatusTone.warning),
      null => ('Not scanned', StatusTone.neutral),
    };

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Audio analysis & voice activity', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Recording timer: ${_formatDuration(_controller.recordingDuration)} / '
            '${_formatDuration(_controller.maxRecordingDuration)}',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            diag == null
                ? 'Audio signal level'
                : 'Audio signal level (${diag.rmsDb.toStringAsFixed(1)} dBFS)',
            style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: AppTokens.spaceXS),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            child: LinearProgressIndicator(
              minHeight: 8,
              value: rmsNormalized,
              color: (diag?.isNearSilence ?? false) ? tokens.warning : tokens.accentAlt,
              backgroundColor: theme.dividerColor,
            ),
          ),
          if (diag?.isNearSilence ?? false) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              'Near silence (< -55 dBFS).',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.warning),
            ),
          ],
          if (diag != null && diag.isClipped) ...[
            const SizedBox(height: AppTokens.spaceS),
            const Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: 'Audio clipping detected',
                tone: StatusTone.warning,
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Audio classifier:', style: theme.textTheme.labelLarge),
              for (final backend in BioSenseAudioBackend.values)
                ChoiceChip(
                  label: Text(backend.label),
                  selected: _controller.audioBackend == backend,
                  onSelected: (_) => _controller.setAudioBackend(backend),
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Voice activity:', style: theme.textTheme.labelLarge),
              StatusPill(label: vadLabel, tone: vadTone),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            VoiceActivityResult.defaultDisclosure,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ],
      ),
    );
  }

  Widget _environmentSummaryCard(
    ThemeData theme,
    AppColorTokens tokens, {
    required FusedBioSenseState fused,
    required double? speechRate,
  }) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Environment summary', style: theme.textTheme.titleLarge),
              StatusPill(
                label: fused.mode.label,
                tone: StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Semantics(
            liveRegion: true,
            child: Text(
              fused.summaryText,
              style: theme.textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            fused.visualConfidenceNote,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: AppTokens.spaceXS),
          Text(
            fused.audioConfidenceNote,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          if (fused.uncertaintyIndicators.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceS),
            for (final indicator in fused.uncertaintyIndicators)
              Text(
                '• $indicator',
                style: theme.textTheme.bodySmall,
              ),
          ],
          const SizedBox(height: AppTokens.spaceL),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              PrimaryAction(
                label: 'Speak summary',
                icon: Icons.volume_up_outlined,
                onPressed: () => _controller.speakSummary(rate: speechRate),
              ),
              SecondaryAction(
                label: 'Stop',
                icon: Icons.stop_outlined,
                onPressed: _controller.stopSpeaking,
              ),
              SecondaryAction(
                label: 'Copy summary',
                icon: Icons.copy_outlined,
                onPressed: () => _copySummary(fused.summaryText),
              ),
              SecondaryAction(
                label: 'Save observation',
                icon: Icons.bookmark_add_outlined,
                onPressed: () => _openSaveObservationSheet(context, fused),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultCard(ThemeData theme) {
    final prediction = _controller.prediction!;
    final audioRes = _controller.audioResult;
    final isYamnet = audioRes?.isMultiLabel ?? false;
    final canSave =
        !_savedCurrentResult && (!prediction.unknown || _acknowledgedUncertain);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isYamnet ? 'Detected audio events (YAMNet 521)' : 'Possible sound class',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Text(
            prediction.unknown ? 'Uncertain — no class reported' : prediction.label,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: prediction.unknown
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 10),
          if (prediction.unknown) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: isYamnet ? 'Below 25% threshold' : 'Below 50% threshold',
                tone: StatusTone.warning,
              ),
            ),
            const SizedBox(height: 10),
          ],
          ConfidenceMeter(
            value: prediction.confidence,
            uncertain: prediction.unknown,
            uncertainMessage: isYamnet
                ? 'Below 25% threshold — audio event prediction is uncertain.'
                : 'Below 50% threshold — result is too uncertain to report a class.',
          ),
          if (isYamnet && audioRes != null && audioRes.predictions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: AppTokens.spaceXS,
              runSpacing: AppTokens.spaceXS,
              children: [
                for (final score in audioRes.predictions.take(5))
                  StatusPill(
                    label:
                        '${score.label} ${(score.confidence * 100).toStringAsFixed(0)}%',
                    tone: score.uncertain ? StatusTone.neutral : StatusTone.info,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            isYamnet
                ? 'Evaluated across 521 AudioSet classes (16 kHz / 0.975 s windows).'
                : 'Extracted ${_controller.featureCount} acoustic MFCC features.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Text(
            isYamnet
                ? 'Warning: Multi-label acoustic event scores do not count speakers or attribute sounds to visible individuals.'
                : 'Warning: Do not confuse prediction confidence with the 43.37% model accuracy, '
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
                  : (checked) =>
                      setState(() => _acknowledgedUncertain = checked ?? false),
              title: const Text(
                'Acknowledge uncertain (<50%) prediction to allow saving',
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: _savedCurrentResult
                    ? 'Saved to VisualMemory'
                    : 'Save to VisualMemory',
                icon: _savedCurrentResult
                    ? Icons.check
                    : Icons.bookmark_add_outlined,
                onPressed:
                    canSave ? () => _savePredictionToVisualMemory(prediction) : null,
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
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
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
    final clipsLabel =
        testSamples == null ? 'held-out test clips' : '$testSamples test clips';
    const categories = [
      'All',
      'Domestic',
      'Livestock',
      'Birds',
      'Amphibian & Insect',
    ];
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
          Text(
            'Supported ESC-50 classes & baseline limits',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            children: [
              for (final category in categories)
                ChoiceChip(
                  label: Text(category),
                  selected: _selectedCategory == category,
                  onSelected: (_) =>
                      setState(() => _selectedCategory = category),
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
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.45),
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
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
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
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w600),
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

  Widget _scopeCard(ThemeData theme) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Scope of this module', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          const Text('• Processes camera frames and audio strictly on this device.'),
          const Text('• Temporary WAV clips and snapshot files are deleted automatically.'),
          const Text('• Track IDs (Person #1, Dog #1) are anonymous and session-local only.'),
          const Text('• Visual and audio confidences are never combined into a single score.'),
          const SizedBox(height: 12),
          Text(
            'This module does not translate animal language, identify people, '
            'estimate metric distance, or guarantee safety.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }

  String _capitalize(String value) =>
      value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';
}

class _SaveObservationSheetBody extends StatefulWidget {
  const _SaveObservationSheetBody({
    required this.defaultObjectName,
    required this.defaultPosition,
    required this.defaultNotes,
    required this.defaultConfidence,
    required this.defaultCategory,
    required this.modelVersion,
    required this.onSave,
  });

  final String defaultObjectName;
  final String defaultPosition;
  final String defaultNotes;
  final double defaultConfidence;
  final String defaultCategory;
  final String modelVersion;
  final Future<void> Function(String label, String position, String notes) onSave;

  @override
  State<_SaveObservationSheetBody> createState() =>
      _SaveObservationSheetBodyState();
}

class _SaveObservationSheetBodyState extends State<_SaveObservationSheetBody> {
  late final TextEditingController _objectController;
  late final TextEditingController _positionController;
  late final TextEditingController _notesController;

  @override
  void initState() {
    super.initState();
    _objectController = TextEditingController(text: widget.defaultObjectName);
    _positionController = TextEditingController(text: widget.defaultPosition);
    _notesController = TextEditingController(text: widget.defaultNotes);
  }

  @override
  void dispose() {
    _objectController.dispose();
    _positionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Preview and edit the text observation before saving locally. '
          'Raw camera images and temporary audio clips are never saved.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _objectController,
          decoration: const InputDecoration(
            labelText: 'Observed label',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _positionController,
          decoration: const InputDecoration(
            labelText: 'Relative position / context',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _notesController,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Notes (editable summary)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppTokens.spaceL),
        PrimaryAction(
          label: 'Confirm & save',
          icon: Icons.bookmark_added_outlined,
          expand: true,
          onPressed: () {
            final label = _objectController.text.trim();
            if (label.isEmpty) return;
            widget.onSave(
              label,
              _positionController.text.trim(),
              _notesController.text.trim(),
            );
          },
        ),
      ],
    );
  }
}

class _SoundRadarBanner extends StatefulWidget {
  const _SoundRadarBanner({
    required this.alert,
    required this.onDismiss,
  });

  final SoundRadarAlert alert;
  final VoidCallback onDismiss;

  @override
  State<_SoundRadarBanner> createState() => _SoundRadarBannerState();
}

class _SoundRadarBannerState extends State<_SoundRadarBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _pulseController.stop();
      _pulseController.value = 1.0;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _categoryHeadline(SoundRadarAlert alert) {
    return switch (alert.category) {
      SoundRadarCategory.smokeFireAlarm => 'FIRE / SMOKE ALARM DETECTED',
      SoundRadarCategory.sirenEmergency => 'EMERGENCY SIREN DETECTED',
      SoundRadarCategory.glassBreak => 'GLASS BREAK DETECTED',
      SoundRadarCategory.carHorn => 'VEHICLE HORN / ALARM DETECTED',
      SoundRadarCategory.babyCry => 'BABY / CHILD CRYING DETECTED',
      SoundRadarCategory.doorbellKnock => 'DOORBELL / KNOCK DETECTED',
      SoundRadarCategory.phoneRing => 'PHONE RINGING DETECTED',
      SoundRadarCategory.dogBark => 'DOG BARKING DETECTED',
    };
  }

  String _formatTimestamp(DateTime ts) {
    final h = ts.hour.toString().padLeft(2, '0');
    final m = ts.minute.toString().padLeft(2, '0');
    final s = ts.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    final alert = widget.alert;
    final accent = alert.isHighUrgency ? tokens.negative : tokens.warning;
    final headline = _categoryHeadline(alert);
    final scoreText = '${(alert.score * 100).round()}%';
    final timeText = _formatTimestamp(alert.timestamp);

    return Semantics(
      liveRegion: true,
      label:
          '$headline. ${alert.matchedLabel} at $scoreText confidence, detected at $timeText. ${alert.description}',
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          final pulse = _pulseController.value;
          final fillAlpha = 0.14 + (0.14 * pulse);
          final borderAlpha = 0.65 + (0.35 * pulse);
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppTokens.spaceL),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: fillAlpha),
              borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              border: Border.all(
                color: accent.withValues(alpha: borderAlpha),
                width: 3,
              ),
            ),
            child: child,
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  alert.isHighUrgency
                      ? Icons.warning_amber_rounded
                      : Icons.notifications_active,
                  size: 32,
                  color: accent,
                ),
                const SizedBox(width: AppTokens.spaceM),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: tokens.ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: AppTokens.spaceXS),
                      Wrap(
                        spacing: AppTokens.spaceS,
                        runSpacing: AppTokens.spaceXS,
                        children: [
                          StatusPill(
                            label: alert.matchedLabel,
                            tone: alert.isHighUrgency
                                ? StatusTone.error
                                : StatusTone.warning,
                          ),
                          StatusPill(
                            label: 'Score $scoreText',
                            tone: StatusTone.info,
                          ),
                          StatusPill(
                            label: timeText,
                            tone: StatusTone.neutral,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTokens.spaceS),
            Text(
              alert.description,
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.ink),
            ),
            const SizedBox(height: AppTokens.spaceM),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: widget.onDismiss,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.close),
                label: const Text('Dismiss alert'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
