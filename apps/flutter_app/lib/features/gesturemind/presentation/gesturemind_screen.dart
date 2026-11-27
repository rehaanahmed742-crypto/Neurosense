import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/voice_feedback.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/inference/mlp_engine.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/asl_reference_catalog.dart';
import '../data/isl_inference_service.dart';
import '../data/isl_learning_store.dart';
import '../data/isl_reference_catalog.dart';
import 'gesturemind_controller.dart';
import 'preview_transform.dart';

enum GestureMindSection { live, reference, learn }

const _quickPhrases = [
  'Help',
  'Water',
  'Pain',
  'Doctor',
  'Yes',
  'No',
  'Thank you',
  'Wait',
];

const _supportedGestures = [
  'call',
  'fist',
  'four',
  'like',
  'no_gesture',
  'ok',
  'one',
  'palm',
  'stop',
  'three',
  'two_up',
];

class GestureMindScreen extends ConsumerStatefulWidget {
  const GestureMindScreen({
    super.key,
    this.controller,
    this.learningStore,
  });

  final GestureMindController? controller;
  final IslLearningStore? learningStore;

  @override
  ConsumerState<GestureMindScreen> createState() => _GestureMindScreenState();
}

class _GestureMindScreenState extends ConsumerState<GestureMindScreen> {
  late final GestureMindController _controller;
  late final bool _ownsController;

  GestureMindSection _section = GestureMindSection.live;
  SignLanguageCatalog _catalogLanguage = SignLanguageCatalog.isl;
  bool _showLandmarks = true;

  // Reference view state
  final TextEditingController _referenceSearchController =
      TextEditingController();
  bool _allowFingerspelling = true;
  IslCategory? _referenceCategory;

  // Composer custom word input
  final TextEditingController _composerWordController = TextEditingController();

  // Learning center state
  final TextEditingController _learnSearchController = TextEditingController();
  IslCategory? _learnCategory;
  IslLearningStore? _learningStore;
  Set<String> _practicedIds = <String>{};
  bool _learningLoaded = false;
  String? _appliedPendingSection;
  String? _appliedPendingQuery;
  String? _appliedPendingLanguage;

  bool get _isAslMode => _controller.mode == GestureRecognitionMode.asl;
  bool get _isSignLanguageMode =>
      _controller.mode == GestureRecognitionMode.isl ||
      _controller.mode == GestureRecognitionMode.asl;
  String get _activeSignCode => _isAslMode ? 'ASL' : 'ISL';

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? GestureMindController();
    _controller.addListener(_onChanged);
    _initLearningStore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _consumePendingHandoffs();
    });
  }

  Future<void> _initLearningStore() async {
    try {
      final store = widget.learningStore ??
          PreferencesIslLearningStore(
            await ref.read(sharedPreferencesProvider.future),
          );
      _learningStore = store;
      final loaded = await store.loadPracticedIds();
      if (!mounted) return;
      setState(() {
        _practicedIds = loaded;
        _learningLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _learningLoaded = true;
      });
    }
  }

  void _consumePendingHandoffs() {
    final pendingSection = ref.read(pendingGestureMindSectionProvider);
    final pendingQuery = ref.read(pendingIslLookupQueryProvider);
    final pendingLanguage = ref.read(pendingSignLanguageProvider);
    final hasNewSection =
        pendingSection != null && pendingSection != _appliedPendingSection;
    final hasNewQuery = pendingQuery != null &&
        pendingQuery.trim().isNotEmpty &&
        pendingQuery != _appliedPendingQuery;
    final hasNewLanguage =
        pendingLanguage != null && pendingLanguage != _appliedPendingLanguage;
    if (!hasNewSection && !hasNewQuery && !hasNewLanguage) return;

    var nextSection = _section;
    var nextLanguage = _catalogLanguage;
    if (hasNewSection) {
      _appliedPendingSection = pendingSection;
      if (pendingSection == 'reference') {
        nextSection = GestureMindSection.reference;
      } else if (pendingSection == 'learn') {
        nextSection = GestureMindSection.learn;
      } else if (pendingSection == 'live') {
        nextSection = GestureMindSection.live;
      }
    }
    if (hasNewLanguage) {
      _appliedPendingLanguage = pendingLanguage;
      nextLanguage = pendingLanguage == 'asl'
          ? SignLanguageCatalog.asl
          : SignLanguageCatalog.isl;
    }
    if (hasNewQuery) {
      _appliedPendingQuery = pendingQuery;
      _referenceSearchController.text = pendingQuery.trim();
      nextSection = GestureMindSection.reference;
    }

    if (mounted) {
      setState(() {
        _section = nextSection;
        _catalogLanguage = nextLanguage;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _referenceSearchController.dispose();
    _composerWordController.dispose();
    _learnSearchController.dispose();
    unawaited(AppVoice.stop());
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _speakGenericPrediction() async {
    final prediction = _controller.prediction;
    if (prediction == null || prediction.unknown) return;
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await AppVoice.speakNow(
      prediction.label.replaceAll('_', ' '),
      rate: rate,
    );
  }

  Future<void> _speakText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await AppVoice.speakNow(trimmed, rate: rate);
  }

  Future<void> _confirmAndSpeakCandidate() async {
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await _controller.confirmAndSpeakCandidateSign(rate: rate);
  }

  void _addReferenceEntryToComposer(IslSignEntry entry) {
    _controller.appendComposedToken(entry.label);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Added "${entry.label}" to Composer.')),
    );
  }

  Future<void> _copyComposedText() async {
    final text = _controller.composedText.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied composed $_activeSignCode text to clipboard.'),
      ),
    );
  }

  Future<void> _sendComposedToSharedContext() async {
    final text = _controller.composedText.trim();
    if (text.isEmpty) return;
    final isAsl = _isAslMode;
    await handoffIslTextToSharedContext(
      ref,
      text: text,
      isAsl: isAsl,
      modelVersion: _controller.islModelVersion ??
          (isAsl ? 'asl-user-composed' : 'isl-user-composed'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Sent confirmed $_activeSignCode text to SharedContext.',
        ),
      ),
    );
    if (GoRouter.maybeOf(context) != null) {
      context.go(AppRoutes.sharedContext);
    }
  }

  Future<void> _saveGenericToVisualMemory(GesturePrediction prediction) async {
    await saveConfirmedObservation(
      ref,
      objectName: prediction.label.replaceAll('_', ' '),
      relativePosition: 'GestureMind generic recognition',
      confidence: prediction.confidence,
      sourceModule: 'gesturemind',
      category: 'Gesture',
      provenance: 'user_confirmed',
      modelVersion: 'hagridv2-singlehand-mlp-v1',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved ${prediction.label.replaceAll('_', ' ')} to VisualMemory.',
        ),
      ),
    );
  }

  Future<void> _togglePracticed(String id) async {
    final next = Set<String>.from(_practicedIds);
    if (next.contains(id)) {
      next.remove(id);
    } else {
      next.add(id);
    }
    setState(() => _practicedIds = next);
    await _learningStore?.savePracticedIds(next);
  }

  Future<void> _clearPracticeProgress() async {
    setState(() => _practicedIds = <String>{});
    await _learningStore?.clear();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(pendingGestureMindSectionProvider, (_, next) {
      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _consumePendingHandoffs();
        });
      }
    });
    ref.listen<String?>(pendingIslLookupQueryProvider, (_, next) {
      if (next != null && next.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _consumePendingHandoffs();
        });
      }
    });
    ref.listen<String?>(pendingSignLanguageProvider, (_, next) {
      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _consumePendingHandoffs();
        });
      }
    });

    final theme = Theme.of(context);
    final status = _controller.status;
    final camera = _controller.camera;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    if (_section != GestureMindSection.live) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(theme, status),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
              child: _section == GestureMindSection.reference
                  ? _buildReferenceView(theme)
                  : _buildLearnView(theme),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (textScale > 1.3 || constraints.maxHeight < 520) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(theme, status),
                _buildScrollableLiveContent(theme, status, camera),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(theme, status),
            Expanded(child: _buildLiveContent(theme, status, camera)),
          ],
        );
      },
    );
  }

  Widget _buildHeader(ThemeData theme, GestureMindStatus status) {
    final buttonLabel = switch (status) {
      GestureMindStatus.running => 'Stop camera',
      GestureMindStatus.starting => 'Starting…',
      GestureMindStatus.stopping => 'Stopping…',
      _ => 'Start camera',
    };
    final enabled = status != GestureMindStatus.starting &&
        status != GestureMindStatus.stopping;

    final subtitleText = switch (_controller.mode) {
      GestureRecognitionMode.isl =>
        'Indian Sign Language (ISL) bimanual mode — independent from HaGRIDv2 generic gestures.',
      GestureRecognitionMode.asl =>
        'American Sign Language (ASL) mode — independent from HaGRIDv2 generic gestures.',
      GestureRecognitionMode.genericGestures =>
        '10 active generic single-hand gestures (+ no_gesture negative class) — not ISL or ASL translation.',
    };

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('GestureMind', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          subtitleText,
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );

    final action = PrimaryAction(
      label: buttonLabel,
      icon: status == GestureMindStatus.running ? Icons.stop : Icons.play_arrow,
      onPressed: !enabled
          ? null
          : () => status == GestureMindStatus.running
              ? _controller.stop()
              : _controller.start(),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              if (constraints.maxWidth < 520 || textScale > 1.3) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleBlock,
                    if (_section == GestureMindSection.live) ...[
                      const SizedBox(height: 10),
                      action,
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: titleBlock),
                  if (_section == GestureMindSection.live) ...[
                    const SizedBox(width: 12),
                    action,
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<GestureMindSection>(
                segments: const [
                  ButtonSegment<GestureMindSection>(
                    value: GestureMindSection.live,
                    icon: Icon(Icons.videocam_outlined),
                    label: Text('Live'),
                  ),
                  ButtonSegment<GestureMindSection>(
                    value: GestureMindSection.reference,
                    icon: Icon(Icons.menu_book_outlined),
                    label: Text('Reference'),
                  ),
                  ButtonSegment<GestureMindSection>(
                    value: GestureMindSection.learn,
                    icon: Icon(Icons.school_outlined),
                    label: Text('Learn'),
                  ),
                ],
                selected: {_section},
                onSelectionChanged: (selection) {
                  ref.read(pendingGestureMindSectionProvider.notifier).state =
                      null;
                  _appliedPendingSection = null;
                  setState(() => _section = selection.first);
                },
              ),
              if (_section == GestureMindSection.live)
                SegmentedButton<GestureRecognitionMode>(
                  segments: const [
                    ButtonSegment<GestureRecognitionMode>(
                      value: GestureRecognitionMode.genericGestures,
                      label: Text('Generic'),
                    ),
                    ButtonSegment<GestureRecognitionMode>(
                      value: GestureRecognitionMode.isl,
                      label: Text('ISL'),
                    ),
                    ButtonSegment<GestureRecognitionMode>(
                      value: GestureRecognitionMode.asl,
                      label: Text('ASL'),
                    ),
                  ],
                  selected: {_controller.mode},
                  onSelectionChanged: (selection) {
                    final next = selection.first;
                    if (next == GestureRecognitionMode.asl) {
                      setState(() => _catalogLanguage = SignLanguageCatalog.asl);
                    } else if (next == GestureRecognitionMode.isl) {
                      setState(() => _catalogLanguage = SignLanguageCatalog.isl);
                    }
                    unawaited(_controller.setMode(next));
                  },
                ),
            ],
          ),
          if (_section == GestureMindSection.live) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _buildReadinessPill(),
                if (_controller.mode == GestureRecognitionMode.isl) ...[
                  ChoiceChip(
                    label: const Text('A–Z / 0–9'),
                    selected: _controller.islTaskMode == IslTaskMode.alphabetDigits,
                    onSelected: (_) => unawaited(
                      _controller.setIslTaskMode(IslTaskMode.alphabetDigits),
                    ),
                  ),
                  ChoiceChip(
                    label: const Text('Words (INCLUDE-50)'),
                    selected: _controller.islTaskMode == IslTaskMode.isolatedWords,
                    onSelected: (_) => unawaited(
                      _controller.setIslTaskMode(IslTaskMode.isolatedWords),
                    ),
                  ),
                ],
                FilterChip(
                  selected: _showLandmarks,
                  label: const Text('Show landmarks'),
                  onSelected: (value) => setState(() => _showLandmarks = value),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReadinessPill() {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    final (String label, Color color, IconData icon) = switch (_controller.mode) {
      GestureRecognitionMode.genericGestures => (
          'HaGRIDv2 11-class · Ready offline',
          tokens.positive,
          Icons.check_circle_outline,
        ),
      GestureRecognitionMode.isl => switch (_controller.islModelAvailability) {
          IslModelAvailability.available => (
              'ISL ready · ${_controller.islModelVersion ?? 'isl-bimanual'}',
              tokens.positive,
              Icons.check_circle_outline,
            ),
          IslModelAvailability.error => (
              'ISL model invalid / error',
              tokens.negative,
              Icons.error_outline,
            ),
          IslModelAvailability.unavailable || IslModelAvailability.unknown => (
              'ISL model not bundled',
              tokens.warning,
              Icons.warning_amber_outlined,
            ),
        },
      GestureRecognitionMode.asl => switch (_controller.islModelAvailability) {
          IslModelAvailability.available => (
              'ASL ready · ${_controller.islModelVersion ?? 'asl-temporal'}',
              tokens.positive,
              Icons.check_circle_outline,
            ),
          IslModelAvailability.error => (
              'ASL model invalid / error',
              tokens.negative,
              Icons.error_outline,
            ),
          IslModelAvailability.unavailable || IslModelAvailability.unknown => (
              'ASL model not bundled',
              tokens.warning,
              Icons.warning_amber_outlined,
            ),
        },
    };
    return Semantics(
      label: 'Model status: $label',
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceM,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: color.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.14 : 0.10,
          ),
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          border: Border.all(color: color.withValues(alpha: 0.34)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScrollableLiveContent(
    ThemeData theme,
    GestureMindStatus status,
    CameraController? camera,
  ) {
    if (status != GestureMindStatus.running ||
        camera == null ||
        !camera.value.isInitialized) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildLiveContent(theme, status, camera),
            if (_isSignLanguageMode) ...[
              const SizedBox(height: 12),
              _islComposerCard(theme),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 240,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _preview(theme, camera),
          ),
        ),
        const SizedBox(height: 12),
        _predictionPanel(theme, _controller.prediction, scrollable: false),
      ],
    );
  }

  Widget _scrollableState(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - 16).clamp(0.0, double.infinity),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }

  Widget _buildLiveContent(
    ThemeData theme,
    GestureMindStatus status,
    CameraController? camera,
  ) {
    if (status == GestureMindStatus.unsupported) {
      return _scrollableState(
        _statusCard(
          theme,
          icon: Icons.block,
          title: 'Not available on this platform',
          body: _controller.errorMessage ??
              'GestureMind camera recognition is Android-only in this build.',
        ),
      );
    }
    if (status == GestureMindStatus.error &&
        _controller.errorCode == 'permission') {
      return _scrollableState(
        PermissionState(
          title: 'Camera permission needed',
          message: _controller.errorMessage ??
              'GestureMind needs camera access to detect gestures.',
          onRequest: _controller.start,
          onOpenSettings: openAppSettings,
        ),
      );
    }
    if (status == GestureMindStatus.error) {
      return _scrollableState(
        ErrorState(
          message: _controller.errorMessage ??
              'The camera pipeline failed to start.',
          onRetry: _controller.start,
        ),
      );
    }
    if (status == GestureMindStatus.starting) {
      return const LoadingState(
        message: 'Preparing camera and hand detection…',
      );
    }
    if (camera == null || !camera.value.isInitialized) {
      if (_isSignLanguageMode) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _islAvailabilityCard(theme),
              const SizedBox(height: 12),
              _islComposerCard(theme),
            ],
          ),
        );
      }
      return _scrollableState(
        EmptyState(
          icon: Icons.videocam_outlined,
          title: 'Ready when you are',
          message:
              'Start the camera to see gestures. Frames are processed on this device and never uploaded.',
          actionLabel: 'Start camera',
          onAction: _controller.start,
        ),
      );
    }

    final prediction = _controller.prediction;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          return Column(
            children: [
              Expanded(flex: 7, child: _preview(theme, camera)),
              Expanded(flex: 5, child: _predictionPanel(theme, prediction)),
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 7, child: _preview(theme, camera)),
            Expanded(flex: 5, child: _predictionPanel(theme, prediction)),
          ],
        );
      },
    );
  }

  Widget _islAvailabilityCard(ThemeData theme) {
    final available = _controller.activeSignModelAvailable;
    final hasError =
        _controller.islModelAvailability == IslModelAvailability.error;
    final isAsl = _isAslMode;
    final code = _activeSignCode;
    final expectedAsset = isAsl
        ? IslInferenceService.defaultAslAssetPath
        : (_controller.islTaskMode == IslTaskMode.isolatedWords
            ? IslInferenceService.defaultTemporalAssetPath
            : IslInferenceService.defaultModelAssetPath);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                available
                    ? Icons.sign_language_outlined
                    : hasError
                        ? Icons.error_outline
                        : Icons.info_outline,
                color: available
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  available
                      ? (isAsl
                          ? 'ASL Recognition Ready'
                          : 'ISL Bimanual Recognition Ready')
                      : hasError
                          ? '$code Model Load Error'
                          : '$code Recognition Model Unavailable',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            available
                ? (isAsl
                    ? 'Start the camera to run dedicated ASL recognition (${_controller.islModelVersion ?? 'asl-temporal'}).'
                    : 'Start the camera to run dedicated bimanual ISL recognition (${_controller.islModelVersion ?? 'isl-bimanual'}).')
                : hasError
                    ? (_controller.islModelError ??
                        'Dedicated $code manifest failed validation.')
                    : 'No trained $code model ($expectedAsset) is bundled in this build. HaGRIDv2 generic gesture outputs are never substituted for $code. You can still start the camera for live MediaPipe hand landmark preview, use the Text & Speech Composer and Quick Phrases, or browse $code Reference and Learn.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              PrimaryAction(
                label: 'Start camera',
                icon: Icons.play_arrow,
                onPressed: _controller.start,
              ),
              SecondaryAction(
                label: 'Open Reference',
                icon: Icons.menu_book_outlined,
                onPressed: () => setState(() {
                  _catalogLanguage = isAsl
                      ? SignLanguageCatalog.asl
                      : SignLanguageCatalog.isl;
                  _section = GestureMindSection.reference;
                }),
              ),
              SecondaryAction(
                label: 'Open Learn Center',
                icon: Icons.school_outlined,
                onPressed: () => setState(() {
                  _catalogLanguage = isAsl
                      ? SignLanguageCatalog.asl
                      : SignLanguageCatalog.isl;
                  _section = GestureMindSection.learn;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusCard(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String body,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 44, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ThemeData theme, CameraController camera) {
    final viewportSize = MediaQuery.sizeOf(context);
    final fallbackFrame = camera.value.previewSize ??
        (viewportSize.height > viewportSize.width &&
                (_controller.frameRotation % 180 == 0)
            ? const Size(480, 640)
            : const Size(640, 480));
    final frame = _controller.frameSize ?? fallbackFrame;
    final handsToPaint = _isSignLanguageMode
        ? _controller.overlayHands
        : (_controller.overlayLandmarks != null
            ? [_controller.overlayLandmarks!]
            : const <List<NormalizedLandmark>>[]);

    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spaceS),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewSize = constraints.biggest;
            final transform = PreviewTransform.fit(
              frameSize: frame,
              rotationDegrees: _controller.frameRotation,
              viewSize: viewSize,
              mirror: _controller.frameMirrored,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: transform.previewRect(viewSize),
                  child: CameraPreview(camera),
                ),
                if (_showLandmarks &&
                    handsToPaint.isNotEmpty &&
                    _controller.frameSize != null)
                  CustomPaint(
                    painter: _LandmarksPainter(
                      hands: handsToPaint,
                      transform: transform,
                    ),
                  ),
                Positioned(
                  right: AppTokens.spaceM,
                  top: AppTokens.spaceM,
                  child: IconAction(
                    icon: Icons.cameraswitch,
                    label: 'Switch front or back camera',
                    onPressed: _controller.canSwitchCamera
                        ? _controller.switchCamera
                        : null,
                  ),
                ),
                Positioned(
                  left: AppTokens.spaceM,
                  bottom: AppTokens.spaceM,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceM,
                      vertical: AppTokens.spaceS,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusControl),
                    ),
                    child: Text(
                      _handOverlayBannerText(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _handOverlayBannerText() {
    if (_isSignLanguageMode) {
      return '${_controller.handCount} hand(s) · Buffer ${_controller.temporalBufferedFrames}/30';
    }
    if (_controller.handCount == 1) return '1 hand detected';
    if (_controller.handCount == 0) return 'No hand detected';
    return 'Two hands detected — single-hand gestures only';
  }

  Widget _predictionPanel(
    ThemeData theme,
    GesturePrediction? prediction, {
    bool scrollable = true,
  }) {
    final content = _isSignLanguageMode
        ? _islPredictionPanelContent(theme, prediction)
        : _genericPredictionPanelContent(theme, prediction);

    if (!scrollable) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: content,
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 20, 20),
      child: content,
    );
  }

  Widget _genericPredictionPanelContent(
    ThemeData theme,
    GesturePrediction? prediction,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Prediction', style: theme.textTheme.titleLarge),
                const SizedBox(height: 14),
                if (prediction == null) ...[
                  Text('Waiting for a hand…', style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 8),
                  Text(
                    'Show one open hand to the camera. 10 active generic single-hand gestures '
                    '(+ no_gesture negative class) — not ISL or ASL translation.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: AppTokens.spaceS),
                  Wrap(
                    spacing: AppTokens.spaceXS,
                    runSpacing: AppTokens.spaceXS,
                    children: [
                      for (final label in _supportedGestures)
                        Chip(
                          label: Text(label),
                          labelStyle: theme.textTheme.labelMedium,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SecondaryAction(
                        label:
                            'Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                        onPressed: _controller.cycleConfidenceThreshold,
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    prediction.unknown
                        ? 'No active gesture / Unknown'
                        : prediction.label.replaceAll('_', ' '),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: prediction.unknown
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (prediction.unknown)
                    StatusPill(
                      label: prediction.isNegativeClass
                          ? 'No active gesture (no_gesture)'
                          : 'Below ${(prediction.threshold * 100).toStringAsFixed(0)}% threshold',
                      tone: StatusTone.warning,
                    ),
                  const SizedBox(height: 10),
                  ConfidenceMeter(
                    value: prediction.confidence,
                    uncertain: prediction.unknown,
                    uncertainMessage: prediction.isNegativeClass
                        ? 'Hand detected with no active target gesture.'
                        : 'Low confidence — the result is shown as uncertain.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    prediction.unknown
                        ? 'No confident target gesture detected. Show a clear single-hand gesture to enable speech.'
                        : 'Press “Speak” to hear this gesture read aloud.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      PrimaryAction(
                        label: 'Speak',
                        icon: Icons.volume_up,
                        onPressed:
                            prediction.unknown ? null : _speakGenericPrediction,
                      ),
                      SecondaryAction(
                        label:
                            'Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                        onPressed: _controller.cycleConfidenceThreshold,
                      ),
                      if (!prediction.unknown)
                        SecondaryAction(
                          label: 'Save to VisualMemory',
                          icon: Icons.bookmark_add_outlined,
                          onPressed: () =>
                              _saveGenericToVisualMemory(prediction),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'HaGRIDv2 baseline: ${AppStrings.disclaimer}',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
  }

  Widget _islPredictionPanelContent(
    ThemeData theme,
    GesturePrediction? prediction,
  ) {
    final stabilized = _controller.islStabilizedLabel;
    final candidate = _controller.pendingCandidate;
    final isAsl = _isAslMode;
    final code = _activeSignCode;
    final expectedAsset = isAsl
        ? IslInferenceService.defaultAslAssetPath
        : (_controller.islTaskMode == IslTaskMode.isolatedWords
            ? IslInferenceService.defaultTemporalAssetPath
            : IslInferenceService.defaultModelAssetPath);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isAsl ? 'ASL Sign Recognition' : 'ISL Bimanual Recognition',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                if (!_controller.activeSignModelAvailable) ...[
                  StatusPill(
                    label: '$code Model Unavailable',
                    tone: StatusTone.warning,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _controller.islModelError ??
                        'No trained $code model is bundled in $expectedAsset. HaGRIDv2 generic outputs are never substituted.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ] else ...[
                  if (prediction == null) ...[
                    Text(
                      'Waiting for $code sign…',
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Show 1 or 2 hands cleanly in frame. Predictions require temporal stabilization before confirming.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ] else ...[
                    Text(
                      prediction.unknown
                          ? 'Unknown / No active $code sign'
                          : GestureMindController.formatSignLabel(
                              prediction.label,
                            ),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: prediction.unknown
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ConfidenceMeter(
                      value: prediction.confidence,
                      uncertain: prediction.unknown,
                      uncertainMessage:
                          'Uncertain or non-sign frame — ignored by stabilizer.',
                    ),
                    const SizedBox(height: 10),
                    if (stabilized != null)
                      StatusPill(
                        label:
                            'Stabilized sign: ${GestureMindController.formatSignLabel(stabilized)}',
                        tone: StatusTone.success,
                      ),
                  ],
                  if (candidate != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius:
                            BorderRadius.circular(AppTokens.radiusControl),
                        color:
                            theme.colorScheme.primary.withValues(alpha: 0.12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Candidate sign ready: ${GestureMindController.formatSignLabel(candidate)}',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              PrimaryAction(
                                label:
                                    'Confirm "${GestureMindController.formatSignLabel(candidate)}"',
                                icon: Icons.check,
                                onPressed: _controller.confirmCandidateSign,
                              ),
                              PrimaryAction(
                                label: 'Confirm & Speak',
                                icon: Icons.volume_up,
                                onPressed: () =>
                                    unawaited(_confirmAndSpeakCandidate()),
                              ),
                              SecondaryAction(
                                label: 'Dismiss',
                                onPressed: _controller.dismissCandidateSign,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SecondaryAction(
                        label:
                            'Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                        onPressed: _controller.cycleConfidenceThreshold,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _islComposerCard(theme),
      ],
    );
  }

  Widget _islComposerCard(ThemeData theme) {
    final composed = _controller.composedText;
    final hasText = composed.trim().isNotEmpty;
    final candidate = _controller.pendingCandidate;
    final code = _activeSignCode;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$code Text & Speech Composer',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const StatusPill(
                label: 'User-confirmed only',
                tone: StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Unstable predictions are never auto-spoken. Confirm recognized signs, tap Quick Phrases, or append tokens below, then speak or send to SharedContext.',
            style: theme.textTheme.bodySmall,
          ),
          if (candidate != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PrimaryAction(
                  label:
                      'Confirm "${GestureMindController.formatSignLabel(candidate)}"',
                  icon: Icons.add_task,
                  onPressed: _controller.confirmCandidateSign,
                ),
                PrimaryAction(
                  label: 'Confirm & Speak',
                  icon: Icons.volume_up,
                  onPressed: () => unawaited(_confirmAndSpeakCandidate()),
                ),
                SecondaryAction(
                  label: 'Dismiss',
                  onPressed: _controller.dismissCandidateSign,
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTokens.radiusControl),
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.4),
              ),
            ),
            child: SelectableText(
              hasText ? composed : 'No composed $code text yet.',
              style: hasText
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Quick Phrases', style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final phrase in _quickPhrases)
                InputChip(
                  label: Text(phrase),
                  onPressed: () => _controller.appendComposedToken(phrase),
                  deleteIcon: const Icon(Icons.volume_up_outlined, size: 16),
                  deleteButtonTooltipMessage: 'Speak "$phrase"',
                  onDeleted: () {
                    _controller.appendComposedToken(phrase);
                    unawaited(_speakText(phrase));
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _composerWordController,
                  decoration: const InputDecoration(
                    labelText: 'Append sign or word',
                    hintText: 'e.g. HELLO or A',
                  ),
                  onSubmitted: (value) {
                    if (value.trim().isEmpty) return;
                    _controller.appendComposedToken(value);
                    _composerWordController.clear();
                  },
                ),
              ),
              const SizedBox(width: 8),
              SecondaryAction(
                label: 'Append',
                onPressed: () {
                  final text = _composerWordController.text;
                  if (text.trim().isEmpty) return;
                  _controller.appendComposedToken(text);
                  _composerWordController.clear();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SecondaryAction(
                label: 'Space',
                onPressed: _controller.composedTokens.isEmpty
                    ? null
                    : _controller.insertSpace,
              ),
              SecondaryAction(
                label: 'Backspace',
                icon: Icons.backspace_outlined,
                onPressed: _controller.composedTokens.isEmpty
                    ? null
                    : _controller.backspace,
              ),
              SecondaryAction(
                label: 'Undo',
                icon: Icons.undo,
                onPressed: _controller.canUndoComposition
                    ? _controller.undoComposition
                    : null,
              ),
              SecondaryAction(
                label: 'Clear',
                onPressed: _controller.composedTokens.isEmpty &&
                        _controller.pendingCandidate == null
                    ? null
                    : _controller.clearComposition,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PrimaryAction(
                label: 'Speak text',
                icon: Icons.volume_up,
                onPressed: hasText ? () => _speakText(composed) : null,
              ),
              SecondaryAction(
                label: 'Stop speech',
                icon: Icons.stop_circle_outlined,
                onPressed: () => unawaited(AppVoice.stop()),
              ),
              SecondaryAction(
                label: 'Copy',
                icon: Icons.copy,
                onPressed: hasText ? _copyComposedText : null,
              ),
              PrimaryAction(
                label: 'Send to SharedContext',
                icon: Icons.send,
                onPressed: hasText ? _sendComposedToSharedContext : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogLanguageToggle() {
    return Align(
      alignment: Alignment.centerLeft,
      child: SegmentedButton<SignLanguageCatalog>(
        segments: const [
          ButtonSegment<SignLanguageCatalog>(
            value: SignLanguageCatalog.isl,
            label: Text('ISL'),
          ),
          ButtonSegment<SignLanguageCatalog>(
            value: SignLanguageCatalog.asl,
            label: Text('ASL'),
          ),
        ],
        selected: {_catalogLanguage},
        onSelectionChanged: (selection) =>
            setState(() => _catalogLanguage = selection.first),
      ),
    );
  }

  List<IslSignEntry> get _activeCatalogEntries =>
      _catalogLanguage == SignLanguageCatalog.asl
          ? AslReferenceCatalog.allEntries
          : IslReferenceCatalog.allEntries;

  String get _activeCatalogCode => _catalogLanguage.label;

  String get _activeCatalogGrammarLabel =>
      _catalogLanguage == SignLanguageCatalog.asl
          ? AslReferenceCatalog.grammarUnavailableLabel
          : IslReferenceCatalog.grammarUnavailableLabel;

  String get _activeCatalogGrammarDisclaimer =>
      _catalogLanguage == SignLanguageCatalog.asl
          ? AslReferenceCatalog.grammarDisclaimer
          : IslReferenceCatalog.grammarDisclaimer;

  List<IslSignEntry> _searchActiveCatalog(
    String query, {
    IslCategory? category,
  }) =>
      _catalogLanguage == SignLanguageCatalog.asl
          ? AslReferenceCatalog.search(query, category: category)
          : IslReferenceCatalog.search(query, category: category);

  LookupOutcome _lookupActiveCatalog(
    String query, {
    required bool allowFingerspellingFallback,
  }) =>
      _catalogLanguage == SignLanguageCatalog.asl
          ? AslReferenceCatalog.lookup(
              query,
              allowFingerspellingFallback: allowFingerspellingFallback,
            )
          : IslReferenceCatalog.lookup(
              query,
              allowFingerspellingFallback: allowFingerspellingFallback,
            );

  Widget _buildReferenceView(ThemeData theme) {
    final query = _referenceSearchController.text;
    final hasQuery = query.trim().isNotEmpty;
    final code = _activeCatalogCode;
    final outcome = hasQuery
        ? _lookupActiveCatalog(
            query,
            allowFingerspellingFallback: _allowFingerspelling,
          )
        : null;
    final browseEntries = hasQuery
        ? const <IslSignEntry>[]
        : _searchActiveCatalog('', category: _referenceCategory);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCatalogLanguageToggle(),
        const SizedBox(height: 12),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusPill(
                    label: _activeCatalogGrammarLabel,
                    tone: StatusTone.warning,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _activeCatalogGrammarDisclaimer,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _referenceSearchController,
                decoration: InputDecoration(
                  labelText: 'Look up word, letter, or number in $code',
                  hintText: 'Try Help, Water, A, 5, or a name to fingerspell',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: hasQuery
                      ? IconButton(
                          tooltip: 'Clear reference query',
                          onPressed: () {
                            _referenceSearchController.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.clear),
                        )
                      : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fingerspelling fallback (A–Z / 0–9)'),
                subtitle: const Text(
                  'Spell missing dictionary words letter-by-letter instead of faking word signs.',
                ),
                value: _allowFingerspelling,
                onChanged: (value) =>
                    setState(() => _allowFingerspelling = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (outcome != null) ...[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(
                      label: outcome.kind == LookupKind.missing
                          ? 'No dictionary match'
                          : outcome.modeLabel,
                      tone: outcome.kind == LookupKind.dictionaryMatch
                          ? StatusTone.success
                          : outcome.kind == LookupKind.fingerspellingFallback
                              ? StatusTone.info
                              : StatusTone.warning,
                    ),
                    Text(
                      'Query: “${outcome.query}”',
                      style: theme.textTheme.titleSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (outcome.kind == LookupKind.dictionaryMatch)
                  for (final entry in outcome.matches)
                    _signReferenceCard(theme, entry)
                else if (outcome.kind == LookupKind.fingerspellingFallback) ...[
                  Text(
                    'Not in offline word dictionary — A–Z / 0–9 fingerspelling fallback:',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tile in outcome.fingerspelling)
                        Chip(label: Text(tile.character)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final tile in outcome.fingerspelling)
                    if (tile.entry != null)
                      _signReferenceCard(theme, tile.entry!),
                ] else
                  EmptyState(
                    icon: Icons.search_off,
                    title: 'No matching $code reference entry',
                    message:
                        'Enable fingerspelling fallback or search an $code letter (A–Z), number (0–9), or common word.',
                  ),
              ],
            ),
          ),
        ] else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterChip(
                selected: _referenceCategory == null,
                label: const Text('All'),
                onSelected: (_) => setState(() => _referenceCategory = null),
              ),
              for (final cat in IslCategory.values)
                FilterChip(
                  selected: _referenceCategory == cat,
                  label: Text(cat.displayName),
                  onSelected: (_) => setState(() => _referenceCategory = cat),
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final entry in browseEntries) _signReferenceCard(theme, entry),
        ],
      ],
    );
  }

  Widget _buildLearnView(ThemeData theme) {
    final activeEntries = _activeCatalogEntries;
    final total = activeEntries.length;
    final practicedCount =
        activeEntries.where((entry) => _practicedIds.contains(entry.id)).length;
    final progress = total == 0 ? 0.0 : (practicedCount / total).clamp(0.0, 1.0);
    final entries = _searchActiveCatalog(
      _learnSearchController.text,
      category: _learnCategory,
    );
    final code = _activeCatalogCode;
    final matchingLiveMode = _catalogLanguage == SignLanguageCatalog.asl
        ? _controller.mode == GestureRecognitionMode.asl &&
            _controller.activeSignModelAvailable
        : _controller.mode == GestureRecognitionMode.isl &&
            _controller.activeSignModelAvailable;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCatalogLanguageToggle(),
        const SizedBox(height: 12),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$code Learning Center',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  StatusPill(
                    label: '$practicedCount / $total practiced',
                    tone: StatusTone.info,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 10),
              Text(
                matchingLiveMode
                    ? 'Live $code model loaded (${_controller.islModelVersion ?? code}). Switch to Live -> $code to test signs; educator review is still recommended.'
                    : 'Self-guided reference mode: automated live $code accuracy scoring is unavailable when no matching live $code model is active/bundled. Mark signs practiced locally after reviewing the guidance.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SecondaryAction(
                    label: 'Reset progress',
                    onPressed:
                        _practicedIds.isEmpty ? null : _clearPracticeProgress,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _learnSearchController,
          decoration: InputDecoration(
            labelText: 'Search $code signs to practice',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _learnSearchController.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear learn search',
                    onPressed: () {
                      _learnSearchController.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.clear),
                  )
                : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              selected: _learnCategory == null,
              label: const Text('All'),
              onSelected: (_) => setState(() => _learnCategory = null),
            ),
            for (final cat in IslCategory.values)
              FilterChip(
                selected: _learnCategory == cat,
                label: Text(cat.displayName),
                onSelected: (_) => setState(() => _learnCategory = cat),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (!_learningLoaded)
          const LoadingState(message: 'Loading local practice progress…')
        else if (entries.isEmpty)
          EmptyState(
            icon: Icons.school_outlined,
            title: 'No matching $code signs',
            message: 'Try clearing the search query or choosing All categories.',
          )
        else
          for (final entry in entries)
            _signReferenceCard(theme, entry, showPracticeToggle: true),
      ],
    );
  }

  Widget _signReferenceCard(
    ThemeData theme,
    IslSignEntry entry, {
    bool showPracticeToggle = false,
  }) {
    final practiced = _practicedIds.contains(entry.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(entry.label, style: theme.textTheme.titleMedium),
                StatusPill(
                  label: entry.handedness.label,
                  tone: entry.handedness == IslHandedness.twoHand
                      ? StatusTone.info
                      : StatusTone.neutral,
                ),
                StatusPill(
                  label: entry.motionLabel,
                  tone: entry.isDynamic ? StatusTone.warning : StatusTone.neutral,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(entry.guidance, style: theme.textTheme.bodyMedium),
            if (entry.variantNote != null) ...[
              const SizedBox(height: 6),
              Text(
                entry.variantNote!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SecondaryAction(
                  label: 'Speak',
                  icon: Icons.volume_up,
                  onPressed: () => _speakText(entry.label),
                ),
                SecondaryAction(
                  label: 'Add to Composer',
                  icon: Icons.add,
                  onPressed: () => _addReferenceEntryToComposer(entry),
                ),
                if (showPracticeToggle)
                  practiced
                      ? PrimaryAction(
                          label: 'Practiced',
                          icon: Icons.check_circle,
                          onPressed: () => _togglePracticed(entry.id),
                        )
                      : SecondaryAction(
                          label: 'Mark practiced',
                          icon: Icons.check_circle_outline,
                          onPressed: () => _togglePracticed(entry.id),
                        ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LandmarksPainter extends CustomPainter {
  const _LandmarksPainter({
    required this.hands,
    required this.transform,
  });

  final List<List<NormalizedLandmark>> hands;
  final PreviewTransform transform;

  static const _connections = [
    [0, 1], [1, 2], [2, 3], [3, 4],
    [0, 5], [5, 6], [6, 7], [7, 8],
    [0, 9], [9, 10], [10, 11], [11, 12],
    [0, 13], [13, 14], [14, 15], [15, 16],
    [0, 17], [17, 18], [18, 19], [19, 20],
    [5, 9], [9, 13], [13, 17],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (var handIdx = 0; handIdx < hands.length; handIdx++) {
      final landmarks = hands[handIdx];
      if (landmarks.length < 21) continue;
      final points = <Offset>[
        for (final lm in landmarks) transform.map(lm.x, lm.y),
      ];
      final lineColor = handIdx == 0
          ? const Color(0xFF34D399)
          : const Color(0xFF22D3EE);
      final dotColor = handIdx == 0
          ? const Color(0xFF7C5CFF)
          : const Color(0xFFF59E0B);
      final paint = Paint()
        ..color = lineColor
        ..strokeWidth = 2;
      for (final pair in _connections) {
        canvas.drawLine(points[pair[0]], points[pair[1]], paint);
      }
      final dot = Paint()..color = dotColor;
      for (final offset in points) {
        canvas.drawCircle(offset, 3.5, dot);
      }
    }
  }

  @override
  bool shouldRepaint(_LandmarksPainter old) =>
      old.hands != hands || old.transform != transform;
}
