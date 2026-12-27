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
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/asl_reference_catalog.dart';
import '../data/continuous_translation_service.dart';
import '../data/cloud_isl_service.dart';
import '../data/local_video_keyframe_source.dart';
import '../data/open_vocab_isl_service.dart';
import '../data/isl_inference_service.dart';
import '../data/isl_learning_store.dart';
import '../data/isl_prototype_service.dart';
import '../data/isl_reference_catalog.dart';
import '../data/recorded_video_translation_service.dart';
import '../domain/continuous_sign_segmenter.dart';
import '../domain/frame_scheduler.dart';
import 'gesturemind_controller.dart';
import 'preview_transform.dart';

enum GestureMindSection { live, video, reference, learn }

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
  late GestureMindController _controller;
  late bool _ownsController;

  GestureMindSection _section = GestureMindSection.live;
  SignLanguageCatalog _catalogLanguage = SignLanguageCatalog.isl;
  bool _showLandmarks = true;
  bool _isFullScreenOpen = false;

  // Snapshot of structural controller properties to avoid full-screen rebuilds
  // on high-frequency frame landmark/prediction updates.
  late GestureMindStatus _lastStatus;
  late GestureRecognitionMode _lastMode;
  late IslTaskMode _lastIslTaskMode;
  late AslTaskMode _lastAslTaskMode;
  late String _lastComposedText;
  late int _lastBridgeHash;
  late bool _lastHearingListening;
  late String _lastHearingTranscript;
  late String? _lastHearingError;
  CameraController? _lastCamera;
  late IslModelAvailability _lastSignAvailability;
  late bool _lastAutoSpeak;
  late int _lastTranscriptHash;
  late bool _lastShowRawTokens;
  late bool _lastAutoFinalize;
  late bool _lastAutoSpeakConfirmed;
  late bool _lastExperimentalSequenceAssist;
  late GestureIslEngine _lastIslEngine;
  late bool _lastCloudProcessingActive;

  // Reference view state
  final TextEditingController _referenceSearchController =
      TextEditingController();
  bool _allowFingerspelling = true;
  IslCategory? _referenceCategory;

  // Composer & reply inputs
  final TextEditingController _composerWordController = TextEditingController();
  final TextEditingController _partnerReplyController = TextEditingController();

  // Recorded video translation state (strictly local on-device)
  final TextEditingController _videoPathController = TextEditingController();
  RecordedVideoTranslationService? _activeVideoService;
  bool _videoProcessing = false;
  double _videoProgress = 0.0;
  RecordedVideoTranslationResult? _videoResult;
  String? _videoError;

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
  bool get _isConversationMode => _controller.isConversationMode;
  bool get _isSignLanguageMode =>
      _controller.mode == GestureRecognitionMode.islConversation ||
      _controller.mode == GestureRecognitionMode.isl ||
      _controller.mode == GestureRecognitionMode.asl;
  String get _activeSignCode => _isAslMode ? 'ASL' : 'ISL';

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? GestureMindController();
    _syncStructuralSnapshot();
    _controller.addListener(_onStructuralControllerChanged);
    _initLearningStore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _consumePendingHandoffs();
    });
  }

  @override
  void didUpdateWidget(covariant GestureMindScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      _controller.removeListener(_onStructuralControllerChanged);
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? GestureMindController();
      _syncStructuralSnapshot();
      _controller.addListener(_onStructuralControllerChanged);
    }
  }

  int _computeBridgeHash() => Object.hashAll([
        for (final t in _controller.bridgeTurns)
          Object.hash(t.role, t.text, t.languageTag),
      ]);

  int _computeTranscriptHash() => Object.hashAll([
        for (final e in _controller.conversationTranscript)
          Object.hash(e.id, e.englishText, e.confirmed, e.edited),
      ]);

  void _syncStructuralSnapshot() {
    _lastStatus = _controller.status;
    _lastMode = _controller.mode;
    _lastIslTaskMode = _controller.islTaskMode;
    _lastAslTaskMode = _controller.aslTaskMode;
    _lastComposedText = _controller.composedText;
    _lastBridgeHash = _computeBridgeHash();
    _lastHearingListening = _controller.isHearingMicListening;
    _lastHearingTranscript = _controller.hearingLiveTranscript;
    _lastHearingError = _controller.hearingMicError;
    _lastCamera = _controller.camera;
    _lastSignAvailability = _controller.islModelAvailability;
    _lastAutoSpeak = _controller.autoSpeakGeneric;
    _lastTranscriptHash = _computeTranscriptHash();
    _lastShowRawTokens = _controller.showRawSignTokens;
    _lastAutoFinalize = _controller.autoFinalizeUtterances;
    _lastAutoSpeakConfirmed = _controller.autoSpeakConfirmedTranslation;
    _lastExperimentalSequenceAssist = _controller.experimentalSequenceAssist;
    _lastIslEngine = _controller.islEngine;
    _lastCloudProcessingActive = _controller.cloudProcessingActive;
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
      } else if (pendingSection == 'video') {
        nextSection = GestureMindSection.video;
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
    _activeVideoService?.cancel();
    _controller.removeListener(_onStructuralControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _referenceSearchController.dispose();
    _composerWordController.dispose();
    _partnerReplyController.dispose();
    _videoPathController.dispose();
    _learnSearchController.dispose();
    unawaited(AppVoice.stop());
    super.dispose();
  }

  void _onStructuralControllerChanged() {
    if (!mounted) return;
    final changed = _lastStatus != _controller.status ||
        _lastMode != _controller.mode ||
        _lastIslTaskMode != _controller.islTaskMode ||
        _lastAslTaskMode != _controller.aslTaskMode ||
        _lastComposedText != _controller.composedText ||
        _lastBridgeHash != _computeBridgeHash() ||
        _lastHearingListening != _controller.isHearingMicListening ||
        _lastHearingTranscript != _controller.hearingLiveTranscript ||
        _lastHearingError != _controller.hearingMicError ||
        !identical(_lastCamera, _controller.camera) ||
        _lastSignAvailability != _controller.islModelAvailability ||
        _lastAutoSpeak != _controller.autoSpeakGeneric ||
        _lastTranscriptHash != _computeTranscriptHash() ||
        _lastShowRawTokens != _controller.showRawSignTokens ||
        _lastAutoFinalize != _controller.autoFinalizeUtterances ||
        _lastAutoSpeakConfirmed != _controller.autoSpeakConfirmedTranslation ||
        _lastExperimentalSequenceAssist !=
            _controller.experimentalSequenceAssist ||
        _lastIslEngine != _controller.islEngine ||
        _lastCloudProcessingActive != _controller.cloudProcessingActive;
    if (!changed) return;
    _syncStructuralSnapshot();
    setState(() {});
  }

  double _currentSpeechRate() {
    try {
      return ref.read(settingsProvider).value?.speechRate ?? 1.0;
    } catch (_) {
      return 1.0;
    }
  }

  Future<void> _speakGenericPrediction(GesturePrediction? prediction) async {
    if (prediction == null || prediction.unknown) return;
    await AppVoice.speakNow(
      prediction.label.replaceAll('_', ' '),
      rate: _currentSpeechRate(),
    );
  }

  Future<void> _speakText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await AppVoice.speakNow(trimmed, rate: _currentSpeechRate());
  }

  Future<void> _confirmAndSpeakCandidate() async {
    await _controller.confirmAndSpeakCandidateSign(rate: _currentSpeechRate());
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

  Future<void> _editComposedTextDialog() async {
    final editCtrl = TextEditingController(text: _controller.composedText);
    final updated = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Edit $_activeSignCode composed text'),
        content: TextField(
          controller: editCtrl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Composed message',
            hintText: 'Enter or refine words',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(editCtrl.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    editCtrl.dispose();
    if (updated != null && mounted) {
      _controller.setComposedText(updated);
    }
  }

  Future<void> _sendComposedToSharedContext() async {
    final text = _controller.composedText.trim();
    if (text.isEmpty) return;
    _controller.recordSignerTurn(text);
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

  Future<void> _openAdvancedSettingsSheet() async {
    await showAppSheet<void>(
      context: context,
      title: 'GestureMind Settings & Diagnostics',
      children: [
        StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final theme = Theme.of(sheetContext);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Confidence threshold: ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final value in const [0.35, 0.45, 0.6, 0.75])
                      ChoiceChip(
                        label: Text('${(value * 100).toStringAsFixed(0)}%'),
                        selected:
                            (_controller.confidenceThreshold - value).abs() <
                                0.01,
                        onSelected: (_) {
                          while (
                              (_controller.confidenceThreshold - value).abs() >=
                                  0.01) {
                            _controller.cycleConfidenceThreshold();
                          }
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Camera preview framing',
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PreviewFitMode>(
                  segments: const [
                    ButtonSegment<PreviewFitMode>(
                      value: PreviewFitMode.contain,
                      icon: Icon(Icons.fit_screen_outlined),
                      label: Text('Contain (Full Hands)'),
                    ),
                    ButtonSegment<PreviewFitMode>(
                      value: PreviewFitMode.cover,
                      icon: Icon(Icons.crop_free_outlined),
                      label: Text('Cover (Fill)'),
                    ),
                  ],
                  selected: {_controller.previewFitMode},
                  onSelectionChanged: (selection) {
                    _controller.setPreviewFitMode(selection.first);
                    setSheetState(() {});
                  },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show hand landmarks'),
                  subtitle: const Text(
                    'Draws 21-point hand skeletons aligned with the camera preview.',
                  ),
                  value: _showLandmarks,
                  onChanged: (value) {
                    setState(() => _showLandmarks = value);
                    setSheetState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show signing framing guide'),
                  subtitle: const Text(
                    'Displays an aligned guide box for 1- or 2-handed signing.',
                  ),
                  value: _controller.showFramingGuide,
                  onChanged: (value) {
                    _controller.toggleFramingGuide(value);
                    setSheetState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-announce generic gestures'),
                  subtitle: const Text(
                    'Respects global Spoken Feedback and 1.5s duplicate cooldown.',
                  ),
                  value: _controller.autoSpeakGeneric,
                  onChanged: (value) {
                    _controller.setAutoSpeakGeneric(value);
                    setSheetState(() {});
                  },
                ),
                const Divider(height: 24),
                Text(
                  'Live ISL Conversation Settings',
                  style: theme.textTheme.titleSmall,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show raw sign tokens (Debug / Research)'),
                  subtitle: const Text(
                    'Displays recognized sign gloss tokens under the English translation.',
                  ),
                  value: _controller.showRawSignTokens,
                  onChanged: (value) {
                    _controller.setShowRawSignTokens(value);
                    setSheetState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-finalize utterances on pause'),
                  subtitle: const Text(
                    'Commits sentences automatically when signing pauses.',
                  ),
                  value: _controller.autoFinalizeUtterances,
                  onChanged: (value) {
                    _controller.setAutoFinalizeUtterances(value);
                    setSheetState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-speak confirmed translations'),
                  subtitle: const Text(
                    'Speaks confirmed continuous translations aloud automatically (off by default).',
                  ),
                  value: _controller.autoSpeakConfirmedTranslation,
                  onChanged: (value) {
                    _controller.setAutoSpeakConfirmedTranslation(value);
                    setSheetState(() {});
                  },
                ),
                const Divider(height: 24),
                Text('Translation Engine',
                    style: theme.textTheme.titleSmall),
                SegmentedButton<GestureIslEngine>(
                  segments: const [
                    ButtonSegment(
                      value: GestureIslEngine.openVocab,
                      label: Text('Online visual model (Experimental)'),
                    ),
                    ButtonSegment(
                      value: GestureIslEngine.offline,
                      label: Text('Offline ISL-CSLTR model (Experimental)'),
                    ),
                  ],
                  selected: {
                    _controller.islEngine == GestureIslEngine.openVocab ||
                            _controller.islEngine == GestureIslEngine.openaiCloud ||
                            _controller.islEngine == GestureIslEngine.hybrid
                        ? GestureIslEngine.openVocab
                        : GestureIslEngine.offline
                  },
                  onSelectionChanged: (selection) {
                    _activeVideoService?.cancel();
                    _controller.setIslEngine(selection.first);
                    setSheetState(() {});
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  _controller.islEngine == GestureIslEngine.openVocab
                      ? 'With session consent, keyframes are sent to your configured '
                          'backend for experimental interpretation. Review every draft.'
                      : 'This experimental model was trained on a limited set of '
                          'sentences. Its real-world accuracy is not established.',
                  style: theme.textTheme.bodySmall,
                ),
                if (_controller.islEngine == GestureIslEngine.openVocab) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('I consent to online sign-frame processing'),
                    subtitle: const Text(
                      'Allows this session to send signing frames to the configured backend.',
                    ),
                    value: _controller.cloudConsent,
                    onChanged: (value) {
                      if (!value) _activeVideoService?.cancel();
                      _controller.setCloudConsent(value);
                      setSheetState(() {});
                    },
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Backend address',
                      helperText:
                          'HTTPS, or HTTP on localhost / trusted LAN (e.g. http://192.168.1.2:8001).',
                    ),
                    onChanged: (value) {
                      _controller.setCloudConnection(
                        baseUrl: value,
                        token: _controller.cloudToken,
                      );
                      setSheetState(() {});
                    },
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Backend access token',
                      helperText: 'Local development token, not a Gemini key.',
                    ),
                    obscureText: true,
                    onChanged: (value) {
                      _controller.setCloudConnection(
                        baseUrl: _controller.cloudBaseUrl,
                        token: value,
                      );
                      setSheetState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: () => _controller.finishCloudUtterance(),
                    child: const Text('Translate current signing window'),
                  ),
                ],
                if (_controller.islEngine == GestureIslEngine.openaiCloud ||
                    _controller.islEngine == GestureIslEngine.hybrid) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title:
                        const Text('I consent to online sign-frame processing'),
                    subtitle: const Text(
                      'Allows this session to send ordered signing frames to the configured backend.',
                    ),
                    value: _controller.cloudConsent,
                    onChanged: (value) {
                      _controller.setCloudConsent(value);
                      setSheetState(() {});
                    },
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Backend address',
                      helperText:
                          'HTTPS, or HTTP on localhost / trusted LAN (e.g. http://192.168.1.2:8001).',
                    ),
                    onChanged: (value) {
                      _controller.setCloudConnection(
                        baseUrl: value,
                        token: _controller.cloudToken,
                      );
                      setSheetState(() {});
                    },
                  ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Backend access token',
                      helperText: 'Local development token, not an OpenAI key.',
                    ),
                    obscureText: true,
                    onChanged: (value) {
                      _controller.setCloudConnection(
                        baseUrl: _controller.cloudBaseUrl,
                        token: value,
                      );
                      setSheetState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: () => _controller.finishCloudUtterance(),
                    child: const Text('Interpret current signing window'),
                  ),
                  FilledButton.tonal(
                    onPressed: () {
                      _controller.cancelCloudInterpretation();
                      setSheetState(() {});
                    },
                    child: const Text('Stop cloud processing'),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Experimental sign-sequence assist'),
                  subtitle: const Text(
                    'Uses isolated 50-word/10K prototypes to build draft word sequences when the continuous sentence model is unavailable. Never claims full English grammar.',
                  ),
                  value: _controller.experimentalSequenceAssist,
                  onChanged: (value) {
                    unawaited(_controller.setExperimentalSequenceAssist(value));
                    setSheetState(() {});
                  },
                ),
                const Divider(height: 24),
                Text('Live Pipeline Diagnostics',
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                ValueListenableBuilder<GestureMindPerformanceSnapshot>(
                  valueListenable: _controller.performanceListenable,
                  builder: (_, perf, __) {
                    return ValueListenableBuilder<GestureOverlayState>(
                      valueListenable: _controller.overlayListenable,
                      builder: (_, overlay, __) {
                        final frameLabel = overlay.frameSize == null
                            ? 'Pending'
                            : '${overlay.frameSize!.width.toInt()}×${overlay.frameSize!.height.toInt()}';
                        return AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Frame: $frameLabel · Rot ${overlay.frameRotation}° · Mirror ${overlay.frameMirrored}',
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Init: cam ${perf.cameraInitMs}ms · model ${perf.modelLoadMs}ms',
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Dispatched: ${perf.framesDispatched} / ${perf.framesReceived} · Dropped: ${perf.totalDropped} (busy ${perf.framesDroppedBusy}, throttled ${perf.framesDroppedThrottled}, stale ${perf.framesDroppedStale})',
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Latency: convert ${perf.lastConversionMs.toStringAsFixed(1)}ms · inference EMA ${perf.emaInferenceMs.toStringAsFixed(1)}ms · interval ${perf.targetIntervalMs}ms',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  'Model scope: ${AppStrings.disclaimer}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _openFullScreenPreview(CameraController camera) async {
    if (_isFullScreenOpen || !mounted) return;
    setState(() => _isFullScreenOpen = true);
    try {
      await showDialog<void>(
        context: context,
        useSafeArea: false,
        barrierDismissible: false,
        builder: (dialogContext) => _FullScreenGesturePreview(
          controller: _controller,
          camera: camera,
          showLandmarks: _showLandmarks,
          isSignLanguageMode: _isSignLanguageMode,
          onToggleLandmarks: () {
            if (mounted) setState(() => _showLandmarks = !_showLandmarks);
          },
          onSpeakGeneric: _speakGenericPrediction,
          onConfirmAndSpeak: _confirmAndSpeakCandidate,
        ),
      );
    } finally {
      if (mounted) setState(() => _isFullScreenOpen = false);
    }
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

    if (_section != GestureMindSection.live) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildCompactHeader(theme, status),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              child: switch (_section) {
                GestureMindSection.video => _buildRecordedVideoView(theme),
                GestureMindSection.reference => _buildReferenceView(theme),
                GestureMindSection.learn => _buildLearnView(theme),
                GestureMindSection.live => const SizedBox.shrink(),
              },
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = MediaQuery.sizeOf(context);
        final mediaPadding = MediaQuery.paddingOf(context);
        final usableHeight = (constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : viewport.height - mediaPadding.vertical)
            .clamp(320.0, 1600.0);
        final isWide = constraints.maxWidth >= 700 && usableHeight >= 460;

        if (isWide &&
            status == GestureMindStatus.running &&
            camera != null &&
            camera.value.isInitialized) {
          final widePreviewHeight = (usableHeight * 0.78).clamp(280.0, 660.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCompactHeader(theme, status),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 7,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: widePreviewHeight,
                            ),
                            child: SizedBox.expand(
                              child: _preview(theme, camera),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 4,
                        child: SingleChildScrollView(
                          child: _predictionPanel(
                            theme,
                            scrollable: false,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCompactHeader(theme, status),
              _buildLiveContent(
                theme,
                status,
                camera,
                usableHeight: usableHeight,
                maxWidth: constraints.maxWidth,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCompactHeader(ThemeData theme, GestureMindStatus status) {
    final buttonLabel = switch (status) {
      GestureMindStatus.running => 'Stop camera',
      GestureMindStatus.starting => 'Starting…',
      GestureMindStatus.stopping => 'Stopping…',
      _ => 'Start camera',
    };
    final enabled = status != GestureMindStatus.starting &&
        status != GestureMindStatus.stopping;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    final titleCluster = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('GestureMind', style: theme.textTheme.headlineSmall),
        _buildReadinessPill(),
      ],
    );

    final actionCluster = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconAction(
          icon: Icons.tune_rounded,
          label: 'GestureMind settings and diagnostics',
          onPressed: _openAdvancedSettingsSheet,
        ),
        if (_section == GestureMindSection.live)
          PrimaryAction(
            label: buttonLabel,
            icon: status == GestureMindStatus.running
                ? Icons.stop
                : Icons.play_arrow,
            onPressed: !enabled
                ? null
                : () => status == GestureMindStatus.running
                    ? _controller.stop()
                    : _controller.start(),
          ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 460 || textScale > 1.3) {
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    titleCluster,
                    actionCluster,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: titleCluster),
                  const SizedBox(width: 8),
                  actionCluster,
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<GestureMindSection>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: const [
                    ButtonSegment<GestureMindSection>(
                      value: GestureMindSection.live,
                      icon: Icon(Icons.videocam_outlined, size: 18),
                      label: Text('Live'),
                    ),
                    ButtonSegment<GestureMindSection>(
                      value: GestureMindSection.video,
                      icon: Icon(Icons.video_file_outlined, size: 18),
                      label: Text('Video'),
                    ),
                    ButtonSegment<GestureMindSection>(
                      value: GestureMindSection.reference,
                      icon: Icon(Icons.menu_book_outlined, size: 18),
                      label: Text('Reference'),
                    ),
                    ButtonSegment<GestureMindSection>(
                      value: GestureMindSection.learn,
                      icon: Icon(Icons.school_outlined, size: 18),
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
              ),
              if (_section == GestureMindSection.live)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<GestureRecognitionMode>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment<GestureRecognitionMode>(
                        value: GestureRecognitionMode.genericGestures,
                        label: Text('Generic'),
                      ),
                      ButtonSegment<GestureRecognitionMode>(
                        value: GestureRecognitionMode.islConversation,
                        label: Text('Live ISL'),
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
                        setState(
                            () => _catalogLanguage = SignLanguageCatalog.asl);
                      } else if (next == GestureRecognitionMode.isl ||
                          next == GestureRecognitionMode.islConversation) {
                        setState(
                            () => _catalogLanguage = SignLanguageCatalog.isl);
                      }
                      unawaited(_controller.setMode(next));
                    },
                  ),
                ),
            ],
          ),
          if (_section == GestureMindSection.live &&
              _isSignLanguageMode &&
              !_isConversationMode) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (_controller.mode == GestureRecognitionMode.isl) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('A–Z / 0–9'),
                      selected:
                          _controller.islTaskMode == IslTaskMode.alphabetDigits,
                      onSelected: (_) => unawaited(
                        _controller.setIslTaskMode(IslTaskMode.alphabetDigits),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('Words (INCLUDE-50)'),
                      selected:
                          _controller.islTaskMode == IslTaskMode.isolatedWords,
                      onSelected: (_) => unawaited(
                        _controller.setIslTaskMode(IslTaskMode.isolatedWords),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('10K Prototype'),
                      selected:
                          _controller.islTaskMode == IslTaskMode.prototype10k,
                      onSelected: (_) => unawaited(
                        _controller.setIslTaskMode(IslTaskMode.prototype10k),
                      ),
                    ),
                  ],
                  if (_controller.mode == GestureRecognitionMode.asl) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('Words (36)'),
                      selected:
                          _controller.aslTaskMode == AslTaskMode.dailyWords,
                      onSelected: (_) => unawaited(
                        _controller.setAslTaskMode(AslTaskMode.dailyWords),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('ASL Prototype'),
                      selected:
                          _controller.aslTaskMode == AslTaskMode.prototypeIndex,
                      onSelected: (_) => unawaited(
                        _controller.setAslTaskMode(AslTaskMode.prototypeIndex),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReadinessPill() {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    final (String label, Color color, IconData icon) =
        switch (_controller.mode) {
      GestureRecognitionMode.genericGestures => (
          'HaGRIDv2 11-class · Ready',
          tokens.positive,
          Icons.check_circle_outline,
        ),
      GestureRecognitionMode.islConversation =>
        _controller.continuousTranslationService.isAvailable
            ? (
                'Live ISL · ${_controller.islModelVersion ?? 'isl-continuous'}',
                tokens.positive,
                Icons.check_circle_outline,
              )
            : _controller.experimentalSequenceAssist &&
                    _controller.activeSignModelAvailable
                ? (
                    'Live ISL · Experimental Sequence',
                    tokens.warning,
                    Icons.science_outlined,
                  )
                : (
                    'Live ISL · Continuous Model Unavailable',
                    tokens.warning,
                    Icons.warning_amber_outlined,
                  ),
      GestureRecognitionMode.isl => switch (_controller.islModelAvailability) {
          IslModelAvailability.available => (
              'ISL · ${_controller.islModelVersion ?? 'isl-bimanual'}',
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
              'ASL · ${_controller.islModelVersion ?? 'asl-temporal'}',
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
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

  Widget _buildLiveContent(
    ThemeData theme,
    GestureMindStatus status,
    CameraController? camera, {
    required double usableHeight,
    required double maxWidth,
  }) {
    if (status == GestureMindStatus.unsupported) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: _statusCard(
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
      return Padding(
        padding: const EdgeInsets.all(16),
        child: PermissionState(
          title: 'Camera permission needed',
          message: _controller.errorMessage ??
              'GestureMind needs camera access to detect gestures.',
          onRequest: _controller.start,
          onOpenSettings: openAppSettings,
        ),
      );
    }
    if (status == GestureMindStatus.error) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ErrorState(
          message: _controller.errorMessage ??
              'The camera pipeline failed to start.',
          onRetry: _controller.start,
        ),
      );
    }
    if (status == GestureMindStatus.starting) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48, horizontal: 16),
        child: LoadingState(
          message: 'Preparing camera and hand detection…',
        ),
      );
    }
    if (camera == null || !camera.value.isInitialized) {
      if (_isConversationMode) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
          child: ValueListenableBuilder<GesturePredictionState>(
            valueListenable: _controller.predictionListenable,
            builder: (_, predState, __) => _conversationTranslationPanel(
                theme, predState,
                cameraOff: true),
          ),
        );
      }
      if (_isSignLanguageMode) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _islAvailabilityCard(theme),
              const SizedBox(height: 12),
              _islComposerCard(theme),
              const SizedBox(height: 12),
              _twoWayBridgeCard(theme),
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.all(16),
        child: EmptyState(
          icon: Icons.videocam_outlined,
          title: 'Ready when you are',
          message:
              'Start the camera to see gestures. Frames are processed on this device and never uploaded.',
          actionLabel: 'Start camera',
          onAction: _controller.start,
        ),
      );
    }

    // Target 55–68% of usable viewport height while occupying full available width.
    final previewHeight = usableHeight < 480
        ? (usableHeight * 0.68).clamp(240.0, 440.0)
        : (usableHeight * 0.60).clamp(300.0, 560.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: maxWidth > 420 ? 8 : 4),
          child: SizedBox(
            key: const ValueKey('gesturemind_camera_viewport_box'),
            width: double.infinity,
            height: previewHeight,
            child: _preview(theme, camera),
          ),
        ),
        const SizedBox(height: 10),
        _predictionPanel(theme, scrollable: false),
      ],
    );
  }

  String _expectedSignAssetPath() {
    if (_isAslMode) {
      return _controller.aslTaskMode == AslTaskMode.prototypeIndex
          ? IslPrototypeService.defaultAslProtoAssetPath
          : IslInferenceService.defaultAslAssetPath;
    }
    return switch (_controller.islTaskMode) {
      IslTaskMode.prototype10k => IslPrototypeService.defaultIslProtoAssetPath,
      IslTaskMode.isolatedWords => IslInferenceService.defaultTemporalAssetPath,
      IslTaskMode.alphabetDigits => IslInferenceService.defaultModelAssetPath,
    };
  }

  Widget _islAvailabilityCard(ThemeData theme) {
    final available = _controller.activeSignModelAvailable;
    final hasError =
        _controller.islModelAvailability == IslModelAvailability.error;
    final isAsl = _isAslMode;
    final code = _activeSignCode;
    final expectedAsset = _expectedSignAssetPath();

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
                  _catalogLanguage =
                      isAsl ? SignLanguageCatalog.asl : SignLanguageCatalog.isl;
                  _section = GestureMindSection.reference;
                }),
              ),
              SecondaryAction(
                label: 'Open Learn Center',
                icon: Icons.school_outlined,
                onPressed: () => setState(() {
                  _catalogLanguage =
                      isAsl ? SignLanguageCatalog.asl : SignLanguageCatalog.isl;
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
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 42, color: theme.colorScheme.primary),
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
    return _CameraViewport(
      controller: _controller,
      camera: camera,
      showLandmarks: _showLandmarks,
      isSignLanguageMode: _isSignLanguageMode,
      onToggleLandmarks: () => setState(() => _showLandmarks = !_showLandmarks),
      onOpenFullScreen: () => _openFullScreenPreview(camera),
    );
  }

  Widget _predictionPanel(
    ThemeData theme, {
    bool scrollable = true,
  }) {
    final content = ValueListenableBuilder<GesturePredictionState>(
      valueListenable: _controller.predictionListenable,
      builder: (_, predState, __) {
        if (_isConversationMode) {
          return _conversationTranslationPanel(theme, predState);
        }
        return _isSignLanguageMode
            ? _islPredictionPanelContent(theme, predState)
            : _genericPredictionPanelContent(theme, predState);
      },
    );

    if (!scrollable) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
        child: content,
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 16, 24),
      child: content,
    );
  }

  Widget _genericPredictionPanelContent(
    ThemeData theme,
    GesturePredictionState predState,
  ) {
    final prediction = predState.prediction;
    final thresholdPct =
        (predState.confidenceThreshold * 100).toStringAsFixed(0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Recognition', style: theme.textTheme.titleMedium),
                  if (prediction != null)
                    StatusPill(
                      label: prediction.unknown
                          ? (prediction.isNegativeClass
                              ? 'No active gesture (no_gesture)'
                              : 'Below $thresholdPct% threshold')
                          : 'Active gesture',
                      tone: prediction.unknown
                          ? StatusTone.warning
                          : StatusTone.success,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (prediction == null) ...[
                Text('Waiting for a hand…', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(
                  'Show one open hand to the camera. 10 active generic single-hand gestures '
                  '(+ no_gesture negative class) — not ISL or ASL translation.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: AppTokens.spaceS),
                Wrap(
                  spacing: AppTokens.spaceXS,
                  runSpacing: AppTokens.spaceXS,
                  children: [
                    for (final label in _supportedGestures)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(label),
                        labelStyle: theme.textTheme.labelSmall,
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
                const SizedBox(height: 8),
                ConfidenceMeter(
                  value: prediction.confidence,
                  uncertain: prediction.unknown,
                  uncertainMessage: prediction.isNegativeClass
                      ? 'Hand detected with no active target gesture.'
                      : 'Low confidence — the result is shown as uncertain.',
                ),
                const SizedBox(height: 8),
                Text(
                  prediction.unknown
                      ? 'No confident target gesture detected. Show a clear single-hand gesture to enable speech.'
                      : 'Press “Speak” to hear this gesture read aloud.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (prediction != null)
                    PrimaryAction(
                      label: 'Speak',
                      icon: Icons.volume_up,
                      onPressed: prediction.unknown
                          ? null
                          : () => _speakGenericPrediction(prediction),
                    ),
                  if (prediction != null && !prediction.unknown)
                    SecondaryAction(
                      label: 'Stop speech',
                      icon: Icons.stop_circle_outlined,
                      onPressed: () => unawaited(AppVoice.stop()),
                    ),
                  SecondaryAction(
                    label: 'Threshold $thresholdPct%',
                    onPressed: _controller.cycleConfidenceThreshold,
                  ),
                  SecondaryAction(
                    label: _showLandmarks ? 'Hide landmarks' : 'Show landmarks',
                    icon: Icons.polyline_outlined,
                    onPressed: () =>
                        setState(() => _showLandmarks = !_showLandmarks),
                  ),
                  if (prediction != null && !prediction.unknown)
                    SecondaryAction(
                      label: 'Save to VisualMemory',
                      icon: Icons.bookmark_add_outlined,
                      onPressed: () => _saveGenericToVisualMemory(prediction),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _islPredictionPanelContent(
    ThemeData theme,
    GesturePredictionState predState,
  ) {
    final prediction = predState.prediction;
    final stabilized = predState.islStabilizedLabel;
    final candidateRecord = predState.pendingCandidateRecord;
    final candidate = candidateRecord?.formattedLabel ??
        (predState.pendingCandidate != null
            ? GestureMindController.formatSignLabel(predState.pendingCandidate!)
            : null);
    final candidateConfPct = candidateRecord == null
        ? null
        : (candidateRecord.confidence * 100).toStringAsFixed(0);
    final topMatches = predState.topSignMatches;
    final isAsl = _isAslMode;
    final code = _activeSignCode;
    final expectedAsset = _expectedSignAssetPath();
    final thresholdPct =
        (predState.confidenceThreshold * 100).toStringAsFixed(0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    isAsl ? 'ASL Sign Recognition' : 'ISL Bimanual Recognition',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (stabilized != null)
                    StatusPill(
                      label:
                          'Stabilized: ${GestureMindController.formatSignLabel(stabilized)}',
                      tone: StatusTone.success,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (!predState.activeSignModelAvailable) ...[
                StatusPill(
                  label: '$code Model Unavailable',
                  tone: StatusTone.warning,
                ),
                const SizedBox(height: 8),
                Text(
                  _controller.islModelError ??
                      'No trained $code model is bundled in $expectedAsset. HaGRIDv2 generic outputs are never substituted.',
                  style: theme.textTheme.bodySmall,
                ),
              ] else ...[
                if (prediction == null) ...[
                  Text(
                    'Waiting for $code sign…',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Keep 1 or 2 hands inside the camera frame. Predictions require temporal stabilization before confirming.',
                    style: theme.textTheme.bodySmall,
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
                ],
                if (topMatches.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Top-3 Sign Candidates',
                    style: theme.textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final match in topMatches)
                        InputChip(
                          label: Text(
                            '${GestureMindController.formatSignLabel(match.label)} '
                            '${(match.similarity * 100).toStringAsFixed(0)}%',
                          ),
                          onPressed: () =>
                              _controller.confirmSpecificCandidate(match.label),
                          deleteIcon: const Icon(
                            Icons.volume_up_outlined,
                            size: 16,
                          ),
                          deleteButtonTooltipMessage:
                              'Confirm & speak "${GestureMindController.formatSignLabel(match.label)}"',
                          onDeleted: () => _controller.confirmSpecificCandidate(
                            match.label,
                            speak: true,
                            rate: _currentSpeechRate(),
                          ),
                        ),
                    ],
                  ),
                ],
                if (candidate != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusControl),
                      color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          candidateConfPct == null
                              ? 'Candidate sign ready: $candidate'
                              : 'Candidate sign ready: $candidate ($candidateConfPct%)',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PrimaryAction(
                              label: 'Confirm "$candidate"',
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
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SecondaryAction(
                      label: 'Threshold $thresholdPct%',
                      onPressed: _controller.cycleConfidenceThreshold,
                    ),
                    SecondaryAction(
                      label:
                          _showLandmarks ? 'Hide landmarks' : 'Show landmarks',
                      icon: Icons.polyline_outlined,
                      onPressed: () =>
                          setState(() => _showLandmarks = !_showLandmarks),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        _islComposerCard(theme),
        const SizedBox(height: 10),
        _twoWayBridgeCard(theme),
      ],
    );
  }

  Widget _islComposerCard(ThemeData theme) {
    final composed = _controller.composedText;
    final hasText = composed.trim().isNotEmpty;
    final code = _activeSignCode;
    final cameraOff = _controller.status != GestureMindStatus.running;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '$code Text & Speech Composer',
                style: theme.textTheme.titleMedium,
              ),
              const StatusPill(
                label: 'User-confirmed only',
                tone: StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Unstable predictions are never auto-spoken. Confirm recognized signs, tap Quick Phrases, or append tokens below, then speak or send to SharedContext.',
            style: theme.textTheme.bodySmall,
          ),
          // Show candidate controls inside Composer only when the recognition
          // card is not rendered (e.g. camera is stopped/idle).
          if (cameraOff)
            ValueListenableBuilder<GesturePredictionState>(
              valueListenable: _controller.predictionListenable,
              builder: (_, predState, __) {
                final candidate = predState.pendingCandidate;
                if (candidate == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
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
                );
              },
            ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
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
          const SizedBox(height: 10),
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
          const SizedBox(height: 10),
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
                label: 'Edit',
                icon: Icons.edit_outlined,
                onPressed: hasText ? _editComposedTextDialog : null,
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
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PrimaryAction(
                label: 'Speak text',
                icon: Icons.volume_up,
                onPressed: hasText
                    ? () {
                        _controller.recordSignerTurn(composed);
                        unawaited(_speakText(composed));
                      }
                    : null,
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

  List<LookupOutcome> _extractBridgeSignGuides(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final entries = _isAslMode
        ? AslReferenceCatalog.allEntries
        : IslReferenceCatalog.allEntries;
    final disclaimer = _isAslMode
        ? AslReferenceCatalog.grammarDisclaimer
        : IslReferenceCatalog.grammarDisclaimer;
    final seen = <String>{};
    final guides = <LookupOutcome>[];

    for (final match in RegExp(r'[A-Za-z0-9]+').allMatches(trimmed)) {
      final token = match.group(0)!;
      final key = token.toLowerCase();
      if (!seen.add(key)) continue;
      final outcome = SignCatalogHelper.lookup(
        entries,
        token,
        disclaimer: disclaimer,
        allowFingerspellingFallback: true,
      );
      if (outcome.kind != LookupKind.missing) {
        guides.add(outcome);
      }
      if (guides.length >= 4) break;
    }
    return guides;
  }

  Widget _twoWayBridgeCard(ThemeData theme) {
    final isListening = _controller.isHearingMicListening;
    final liveTranscript = _controller.hearingLiveTranscript.trim();
    final micError = _controller.hearingMicError;
    final turns = _controller.bridgeTurns;
    final code = _activeSignCode;

    String guideSource = liveTranscript;
    if (guideSource.isEmpty) {
      for (final turn in turns.reversed) {
        if (turn.isSpeaker && turn.text.trim().isNotEmpty) {
          guideSource = turn.text;
          break;
        }
      }
    }
    final signGuides = _extractBridgeSignGuides(guideSource);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.record_voice_over_outlined,
                color: theme.colorScheme.primary,
              ),
              Text(
                'Hearing Speaker <-> Signer',
                style: theme.textTheme.titleMedium,
              ),
              StatusPill(
                label: isListening ? 'Listening…' : 'Two-Way Bridge',
                tone: isListening ? StatusTone.success : StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Face-to-face conversation bridge: capture a hearing speaker’s voice as large live captions with auto $code sign guides, and speak or confirm signs back.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PrimaryAction(
                label: isListening ? 'Stop Listening' : 'Reply by Voice (Mic)',
                icon: isListening ? Icons.stop : Icons.mic,
                onPressed: () => unawaited(
                  isListening
                      ? _controller.stopHearingVoiceReply()
                      : _controller.startHearingVoiceReply(),
                ),
              ),
              SecondaryAction(
                label: 'Clear thread',
                onPressed: turns.isEmpty && liveTranscript.isEmpty
                    ? null
                    : _controller.clearBridgeTurns,
              ),
            ],
          ),
          if (micError != null) ...[
            const SizedBox(height: 8),
            Text(
              micError,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            label: liveTranscript.isNotEmpty
                ? 'Hearing speaker caption: $liveTranscript'
                : 'Hearing speaker captions waiting',
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.45,
                ),
                borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                border: Border.all(
                  width: 1.5,
                  color: isListening
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outline.withValues(alpha: 0.5),
                ),
              ),
              child: SelectableText(
                liveTranscript.isNotEmpty
                    ? liveTranscript
                    : 'Tap "Reply by Voice (Mic)" so a hearing speaker can talk and display live captions here.',
                style: liveTranscript.isNotEmpty
                    ? theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      )
                    : theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
              ),
            ),
          ),
          if (signGuides.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Auto $code Sign Guide',
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: 6),
            for (final outcome in signGuides) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                  border: Border.all(
                    color: theme.colorScheme.outline.withValues(alpha: 0.35),
                  ),
                ),
                child: outcome.kind == LookupKind.dictionaryMatch
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                outcome.matches.first.label,
                                style: theme.textTheme.titleSmall,
                              ),
                              StatusPill(
                                label: outcome.matches.first.handedness.label,
                                tone: outcome.matches.first.handedness ==
                                        IslHandedness.twoHand
                                    ? StatusTone.info
                                    : StatusTone.neutral,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            outcome.matches.first.guidance,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Fingerspell "${outcome.query}" ($code):',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final tile in outcome.fingerspelling)
                                Chip(label: Text(tile.character)),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          ],
          if (turns.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Recent Two-Way Turns',
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: 6),
            for (final indexed in (() {
              final start = turns.length > 6 ? turns.length - 6 : 0;
              return List.generate(
                turns.length - start,
                (offset) =>
                    (index: start + offset, turn: turns[start + offset]),
              );
            })())
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: indexed.turn.isSigner
                      ? theme.colorScheme.primary.withValues(alpha: 0.10)
                      : theme.colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.35,
                        ),
                  borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            indexed.turn.isSigner
                                ? 'Signer (${indexed.turn.languageTag})'
                                : 'Hearing Speaker',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: indexed.turn.isSigner
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.secondary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit turn',
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: () => unawaited(
                            _editBridgeTurnDialog(
                                indexed.index, indexed.turn.text),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete turn',
                          icon: const Icon(Icons.delete_outline, size: 16),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: () =>
                              _controller.deleteBridgeTurn(indexed.index),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      indexed.turn.text,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final field = TextField(
                controller: _partnerReplyController,
                decoration: const InputDecoration(
                  labelText: 'Typed partner reply',
                  hintText: 'Hearing partner can type a response here',
                ),
                onSubmitted: (value) {
                  if (value.trim().isEmpty) return;
                  _controller.addTypedPartnerReply(value);
                  _partnerReplyController.clear();
                },
              );
              final sendButton = SecondaryAction(
                label: 'Send reply',
                onPressed: () {
                  final text = _partnerReplyController.text.trim();
                  if (text.isEmpty) return;
                  _controller.addTypedPartnerReply(text);
                  _partnerReplyController.clear();
                },
              );
              if (constraints.maxWidth < 360 || textScale > 1.3) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field,
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: sendButton,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 8),
                  sendButton,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<String?> _showTextEditDialog({
    required String title,
    required String label,
    required String initialText,
  }) async {
    final editCtrl = TextEditingController(text: initialText);
    final updated = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: editCtrl,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(editCtrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    editCtrl.dispose();
    return updated?.trim().isEmpty ?? true ? null : updated!.trim();
  }

  Future<void> _editCurrentSubtitleDialog(String current) async {
    final updated = await _showTextEditDialog(
      title: 'Edit Live English Translation',
      label: 'English sentence',
      initialText: current,
    );
    if (updated != null && mounted) {
      _controller.editCurrentSubtitle(updated);
    }
  }

  Future<void> _editTranscriptEntryDialog(
    ConversationTranscriptEntry entry,
  ) async {
    final updated = await _showTextEditDialog(
      title: 'Correct Transcript Entry',
      label: 'English sentence',
      initialText: entry.englishText,
    );
    if (updated != null && mounted) {
      _controller.editTranscriptEntry(entry.id, updated);
    }
  }

  Future<void> _editBridgeTurnDialog(int index, String initialText) async {
    final updated = await _showTextEditDialog(
      title: 'Edit Conversation Turn',
      label: 'Message',
      initialText: initialText,
    );
    if (updated != null && mounted) {
      _controller.editBridgeTurn(index, updated);
    }
  }

  Future<void> _editVideoSegmentDialog(int index, String initialText) async {
    final result = _videoResult;
    if (result == null || index < 0 || index >= result.segments.length) return;
    final updated = await _showTextEditDialog(
      title: 'Edit Subtitle Segment #${index + 1}',
      label: 'English subtitle',
      initialText: initialText,
    );
    if (updated != null && mounted) {
      final nextSegments = List<VideoSubtitleSegment>.of(result.segments);
      nextSegments[index] = nextSegments[index].copyWith(englishText: updated);
      setState(() {
        _videoResult = RecordedVideoTranslationResult(
          videoPath: result.videoPath,
          segments: nextSegments,
          modelAvailable: result.modelAvailable,
          statusMessage: result.statusMessage,
        );
      });
    }
  }

  Future<void> _copyTranslationText(String text,
      {String kind = 'translation'}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $kind to clipboard.')),
    );
  }

  Future<void> _sendSubtitleToSharedContext(LiveSubtitleState sub) async {
    final text = sub.englishText.trim();
    if (text.isEmpty || sub.status == SubtitleStatus.uncertain) return;
    final provenance = sub.provenance == TranslationProvenance.userCorrected
        ? 'isl_user_edited'
        : 'isl_translated';
    _controller.confirmCurrentSubtitle();
    await handoffIslTextToSharedContext(
      ref,
      text: text,
      isAsl: false,
      modelVersion: sub.modelVersion ?? 'isl-continuous-translator-v1',
      provenanceOverride: provenance,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Sent ISL English translation to SharedContext.'),
      ),
    );
    if (GoRouter.maybeOf(context) != null) {
      context.go(AppRoutes.sharedContext);
    }
  }

  (String, StatusTone) _subtitleStatusBadge(LiveSubtitleState sub) {
    return switch (sub.status) {
      SubtitleStatus.unavailable => (
          'Model Unavailable',
          StatusTone.warning,
        ),
      SubtitleStatus.partial => ('Live Draft', StatusTone.info),
      SubtitleStatus.finalized => (
          'Draft — awaiting confirmation',
          StatusTone.info,
        ),
      SubtitleStatus.uncertain => ('Uncertain', StatusTone.warning),
      SubtitleStatus.userCorrected => ('User-Corrected', StatusTone.info),
      SubtitleStatus.confirmed => ('Confirmed', StatusTone.success),
      SubtitleStatus.idle => ('Listening for Signs', StatusTone.neutral),
    };
  }

  Widget _isharaWordCard(ThemeData theme) {
    final words = _controller.isharaWords;
    final status = switch (_controller.isharaStatus) {
      'recognizing' => ('Recognizing…', StatusTone.info),
      'ready' => ('Ready', StatusTone.success),
      'error' => ('Unavailable', StatusTone.warning),
      _ => ('Idle', StatusTone.neutral),
    };
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Ishara ISL Words (On-Device)',
                  style: theme.textTheme.titleMedium),
              StatusPill(label: status.$1, tone: status.$2),
              const StatusPill(label: '315 words · MIT model', tone: StatusTone.info),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'MediaPipe hand + pose landmarks are classified locally by the '
            'Ishara ONNX Transformer. Isolated words only — never a full '
            'sentence and never spoken without confirmation.',
            style: theme.textTheme.bodySmall,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('On-device word recognition'),
            value: _controller.isharaEnabled,
            onChanged: (value) {
              setState(() => _controller.setIsharaEnabled(value));
            },
          ),
          if (words.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                _controller.isharaEnabled
                    ? 'Sign one clear word and hold it briefly.'
                    : 'Disabled. Enable above to recognize isolated ISL words.',
                style: theme.textTheme.bodySmall,
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final word in words.take(5))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 130,
                          child: Text(
                            word.word,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: word.confidence.clamp(0.0, 1.0),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${(word.confidence * 100).toStringAsFixed(0)}%',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SecondaryAction(
                    label: 'Add top word to transcript',
                    icon: Icons.add,
                    onPressed: words.isNotEmpty && words.first.confidence >= 0.3
                        ? () => _controller.addIsharaWordToTranscript(words.first)
                        : null,
                  ),
                ),
              ],
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: SecondaryAction(
              label: 'Recognize current window',
              icon: Icons.auto_awesome,
              onPressed: _controller.isharaBusy
                  ? null
                  : () => unawaited(_controller.recognizeIsharaWord()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _conversationTranslationPanel(
    ThemeData theme,
    GesturePredictionState predState, {
    bool cameraOff = false,
  }) {
    final sub = predState.liveSubtitle;
    final (badgeLabel, badgeTone) = _subtitleStatusBadge(sub);
    final transcript = _controller.conversationTranscript;
    final hasSpeakable = sub.isSpeakable ||
        (!sub.hasText && transcript.any((entry) => entry.confirmed));
    final currentText = sub.englishText.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'LIVE ENGLISH TRANSLATION',
                    style: theme.textTheme.labelLarge?.copyWith(
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  StatusPill(label: badgeLabel, tone: badgeTone),
                  StatusPill(
                    label: _controller.islEngine == GestureIslEngine.offline
                        ? (_controller.continuousTranslationService.isAvailable
                            ? 'Engine: ${_controller.continuousTranslationService.modelVersion ?? 'ISL-CSLTR'} (Experimental)'
                            : 'Engine: Offline model unavailable')
                        : 'Engine: ${sub.modelVersion ?? 'Online visual model'}',
                    tone: _controller.islEngine == GestureIslEngine.offline
                        ? StatusTone.neutral
                        : StatusTone.info,
                  ),
                  if (_controller.signingDetected)
                    const StatusPill(
                      label: 'Signing Detected',
                      tone: StatusTone.success,
                    ),
                  if (_controller.translating)
                    const StatusPill(
                      label: 'Translating...',
                      tone: StatusTone.info,
                    ),
                  StatusPill(
                    label: _controller.trackingHealth,
                    tone: _controller.handCount == 2
                        ? StatusTone.success
                        : StatusTone.warning,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                label: sub.hasText
                    ? 'Live English translation: $currentText'
                    : badgeLabel,
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius:
                        BorderRadius.circular(AppTokens.radiusControl),
                    border: Border.all(
                      color: sub.status == SubtitleStatus.uncertain ||
                              sub.status == SubtitleStatus.unavailable
                          ? theme.colorScheme.outline
                          : theme.colorScheme.primary.withValues(alpha: 0.6),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (sub.hasText)
                        SelectableText(
                          currentText,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: sub.status == SubtitleStatus.uncertain
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurface,
                          ),
                        )
                      else if (sub.status == SubtitleStatus.unavailable)
                        Text(
                          sub.statusDetail ??
                              'Continuous ISL-to-English sentence model (isl-continuous-translator-v1) is not bundled yet. Live ISL Conversation refuses to leak A–Z alphabet predictions or invent fake translations.',
                          style: theme.textTheme.bodyMedium,
                        )
                      else
                        Text(
                          cameraOff
                              ? 'Start the camera to sign naturally in ISL, or use Experimental Sign-Sequence Assist / Manual Edit below.'
                              : 'Sign naturally in front of the camera. Live English subtitles will appear here as sentences form.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (sub.statusDetail != null && sub.hasText) ...[
                        const SizedBox(height: 6),
                        Text(
                          sub.statusDetail!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (_controller.showRawSignTokens &&
                          sub.signTokens.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final tok in sub.signTokens)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  GestureMindController.formatSignLabel(tok),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (cameraOff)
                    PrimaryAction(
                      label: 'Start camera',
                      icon: Icons.play_arrow,
                      onPressed: _controller.start,
                    ),
                  PrimaryAction(
                    label: 'Confirm sentence',
                    icon: Icons.check,
                    onPressed:
                        sub.hasText &&
                                sub.status != SubtitleStatus.uncertain &&
                                sub.status != SubtitleStatus.confirmed
                            ? () => _controller.confirmCurrentSubtitle()
                            : null,
                  ),
                  SecondaryAction(
                    label: 'Finish sentence',
                    icon: Icons.done_all,
                    onPressed: _controller.finishCurrentUtterance,
                  ),
                  SecondaryAction(
                    label: 'Edit',
                    icon: Icons.edit_outlined,
                    onPressed: () => unawaited(
                      _editCurrentSubtitleDialog(currentText),
                    ),
                  ),
                  SecondaryAction(
                    label: 'Repeat',
                    icon: Icons.replay,
                    onPressed: _controller.repeatCurrentSigning,
                  ),
                  PrimaryAction(
                    label: 'Speak',
                    icon: Icons.volume_up,
                    onPressed: hasSpeakable
                        ? () => unawaited(
                              _controller.speakCurrentOrConfirmedTranslation(
                                rate: _currentSpeechRate(),
                              ),
                            )
                        : null,
                  ),
                  SecondaryAction(
                    label: 'Stop speech',
                    icon: Icons.stop_circle_outlined,
                    onPressed: () => unawaited(AppVoice.stop()),
                  ),
                  SecondaryAction(
                    label: 'Copy',
                    icon: Icons.copy,
                    onPressed: sub.hasText
                        ? () => unawaited(_copyTranslationText(currentText))
                        : null,
                  ),
                  PrimaryAction(
                    label: 'Send to SharedContext',
                    icon: Icons.send,
                    onPressed:
                        sub.hasText && sub.status != SubtitleStatus.uncertain
                            ? () => unawaited(_sendSubtitleToSharedContext(sub))
                            : null,
                  ),
                ],
              ),
              if (sub.status == SubtitleStatus.unavailable) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SecondaryAction(
                    label: _controller.experimentalSequenceAssist
                        ? 'Disable Experimental Sign-Sequence Assist'
                        : 'Enable Experimental Sign-Sequence Assist',
                    icon: Icons.science_outlined,
                    onPressed: () => unawaited(
                      _controller.setExperimentalSequenceAssist(
                        !_controller.experimentalSequenceAssist,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _isharaWordCard(theme),
        const SizedBox(height: 12),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    'Confirmed Conversation Transcript',
                    style: theme.textTheme.titleMedium,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      SecondaryAction(
                        label: 'Undo',
                        icon: Icons.undo,
                        onPressed: _controller.canUndoTranscript
                            ? _controller.undoLastTranscriptEntry
                            : null,
                      ),
                      SecondaryAction(
                        label: 'Speak all',
                        icon: Icons.volume_up_outlined,
                        onPressed: transcript.isNotEmpty
                            ? () => unawaited(
                                  _controller.speakFullConversationTranscript(
                                    rate: _currentSpeechRate(),
                                  ),
                                )
                            : null,
                      ),
                      SecondaryAction(
                        label: 'Clear',
                        onPressed: transcript.isNotEmpty || sub.hasText
                            ? _controller.clearConversationTranscript
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (transcript.isEmpty)
                Text(
                  'Confirmed translations and user corrections appear here.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                for (final entry in transcript.reversed)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusControl),
                      border: Border.all(
                        color:
                            theme.colorScheme.outline.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: StatusPill(
                                label: entry.edited
                                    ? 'Edited'
                                    : entry.confirmed
                                        ? 'Confirmed'
                                        : 'Auto-finalized',
                                tone: entry.confirmed || entry.edited
                                    ? StatusTone.success
                                    : StatusTone.info,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Speak sentence',
                              icon: const Icon(Icons.volume_up_outlined,
                                  size: 18),
                              onPressed: () =>
                                  unawaited(_speakText(entry.englishText)),
                            ),
                            IconButton(
                              tooltip: 'Edit sentence',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () =>
                                  unawaited(_editTranscriptEntryDialog(entry)),
                            ),
                            IconButton(
                              tooltip: 'Look up in ISL Reference',
                              icon: const Icon(Icons.menu_book_outlined,
                                  size: 18),
                              onPressed: () => setState(() {
                                _catalogLanguage = SignLanguageCatalog.isl;
                                _referenceSearchController.text =
                                    entry.englishText;
                                _section = GestureMindSection.reference;
                              }),
                            ),
                            IconButton(
                              tooltip: 'Delete entry',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () =>
                                  _controller.deleteTranscriptEntry(entry.id),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          entry.englishText,
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _twoWayBridgeCard(theme),
      ],
    );
  }

  Future<void> _processLocalVideo() async {
    final path = _videoPathController.text.trim();
    if (path.isEmpty) {
      setState(() => _videoError = 'Enter or select a local video file path.');
      return;
    }
    _activeVideoService?.cancel();
    final useOpenVocab =
        _controller.islEngine != GestureIslEngine.offline;
    if (useOpenVocab && !_controller.cloudConsent) {
      setState(() => _videoError =
          'Enable session consent in Translation Engine settings first.');
      return;
    }
    final service = RecordedVideoTranslationService(
      translationService: _controller.continuousTranslationService,
      cloudConsent: () => _controller.cloudConsent,
      openVocabService: useOpenVocab
          ? OpenVocabIslService(
              baseUrl: _controller.cloudBaseUrl,
              token: _controller.cloudToken,
            )
          : null,
      keyframeSource: useOpenVocab
          ? const PlatformVideoKeyframeSource()
          : null,
    );
    _activeVideoService = service;
    setState(() {
      _videoProcessing = true;
      _videoProgress = 0.0;
      _videoError = null;
    });
    try {
      final result = await service.processVideo(
        path,
        confidenceThreshold: _controller.confidenceThreshold,
        onProgress: (p) {
          if (mounted) {
            setState(() => _videoProgress = p.clamp(0.0, 1.0));
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _videoResult = result;
        _videoProcessing = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _videoError = '$error';
        _videoProcessing = false;
      });
    }
  }

  Widget _buildRecordedVideoView(ThemeData theme) {
    final result = _videoResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Recorded ISL Video Translation',
                    style: theme.textTheme.titleMedium,
                  ),
                  StatusPill(
                    label: _controller.islEngine == GestureIslEngine.offline
                        ? 'On-Device Only · No Upload'
                        : 'Keyframes sent for AI translation',
                    tone: StatusTone.info,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _controller.islEngine == GestureIslEngine.offline
                    ? 'Translate a local ISL video into timestamped English subtitles with the limited offline model. The video is read locally and never uploaded.'
                    : 'Translate a local ISL video into timestamped English subtitles using the same open-vocabulary pipeline as the camera tab. Only sampled keyframes are sent; the raw video is never uploaded.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _videoPathController,
                decoration: const InputDecoration(
                  labelText: 'Local video file path',
                  hintText: '/storage/emulated/0/Download/isl_sample.mp4',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PrimaryAction(
                    label: _videoProcessing
                        ? 'Processing…'
                        : 'Translate Local Video',
                    icon: Icons.subtitles_outlined,
                    onPressed: _videoProcessing
                        ? null
                        : () => unawaited(_processLocalVideo()),
                  ),
                  if (_videoProcessing)
                    SecondaryAction(
                      label: 'Cancel',
                      icon: Icons.cancel_outlined,
                      onPressed: () {
                        _activeVideoService?.cancel();
                        setState(() => _videoProcessing = false);
                      },
                    ),
                  if (_videoError != null && !_videoProcessing)
                    SecondaryAction(
                      label: 'Retry',
                      icon: Icons.refresh,
                      onPressed: () => unawaited(_processLocalVideo()),
                    ),
                ],
              ),
              if (_videoProcessing) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: _videoProgress),
              ],
              if (_videoError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _videoError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (result != null) ...[
          const SizedBox(height: 12),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Generated English Subtitles',
                      style: theme.textTheme.titleMedium,
                    ),
                    StatusPill(
                      label: result.modelAvailable
                          ? '${result.segments.length} segments'
                          : 'Model Unavailable',
                      tone: result.modelAvailable
                          ? StatusTone.success
                          : StatusTone.warning,
                    ),
                  ],
                ),
                if (result.statusMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(result.statusMessage!,
                      style: theme.textTheme.bodyMedium),
                ],
                if (result.segments.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SecondaryAction(
                        label: 'Copy SRT',
                        icon: Icons.copy,
                        onPressed: () => unawaited(
                          _copyTranslationText(
                            result.toSrt(),
                            kind: 'SRT subtitles',
                          ),
                        ),
                      ),
                      SecondaryAction(
                        label: 'Copy VTT',
                        icon: Icons.copy,
                        onPressed: () => unawaited(
                          _copyTranslationText(
                            result.toVtt(),
                            kind: 'VTT subtitles',
                          ),
                        ),
                      ),
                      SecondaryAction(
                        label: 'Copy TXT',
                        icon: Icons.copy,
                        onPressed: () => unawaited(
                          _copyTranslationText(
                            result.toPlainText(),
                            kind: 'plain transcript',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < result.segments.length; i++)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(result.segments[i].englishText),
                      subtitle: Text(
                        '${result.segments[i].startMs}ms – ${result.segments[i].endMs}ms',
                      ),
                      trailing: IconButton(
                        tooltip: 'Edit subtitle segment',
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => unawaited(
                          _editVideoSegmentDialog(
                            i,
                            result.segments[i].englishText,
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ],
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
    final progress =
        total == 0 ? 0.0 : (practicedCount / total).clamp(0.0, 1.0);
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
            message:
                'Try clearing the search query or choosing All categories.',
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
                  tone:
                      entry.isDynamic ? StatusTone.warning : StatusTone.neutral,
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

/// Isolated camera viewport that keeps [CameraPreview] inside a [RepaintBoundary]
/// and updates landmark overlays independently via [GestureMindController.overlayListenable].
class _CameraViewport extends StatelessWidget {
  const _CameraViewport({
    required this.controller,
    required this.camera,
    required this.showLandmarks,
    required this.isSignLanguageMode,
    required this.onToggleLandmarks,
    required this.onOpenFullScreen,
    this.isFullScreen = false,
  });

  final GestureMindController controller;
  final CameraController camera;
  final bool showLandmarks;
  final bool isSignLanguageMode;
  final VoidCallback onToggleLandmarks;
  final VoidCallback onOpenFullScreen;
  final bool isFullScreen;

  @override
  Widget build(BuildContext context) {
    final viewportSize = MediaQuery.sizeOf(context);

    return ClipRRect(
      borderRadius: BorderRadius.circular(
        isFullScreen ? 0 : AppTokens.radiusCard,
      ),
      child: ColoredBox(
        color: Colors.black,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewSize = constraints.biggest;
            return ValueListenableBuilder<GestureOverlayState>(
              valueListenable: controller.overlayListenable,
              builder: (_, overlay, previewChild) {
                final fallbackFrame = camera.value.previewSize ??
                    (viewportSize.height > viewportSize.width &&
                            (overlay.frameRotation % 180 == 0)
                        ? const Size(480, 640)
                        : const Size(640, 480));
                final frame = overlay.frameSize ?? fallbackFrame;
                final transform = PreviewTransform.fit(
                  frameSize: frame,
                  rotationDegrees: overlay.frameRotation,
                  viewSize: viewSize,
                  mirror: overlay.frameMirrored,
                  fitMode: overlay.fitMode,
                );
                final rect = transform.previewRect(viewSize);

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fromRect(
                      rect: rect,
                      child: previewChild!,
                    ),
                    if ((showLandmarks &&
                            overlay.hands.isNotEmpty &&
                            overlay.frameSize != null) ||
                        overlay.showFramingGuide)
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _LandmarksPainter(
                            hands: showLandmarks && overlay.frameSize != null
                                ? overlay.hands
                                : const [],
                            transform: transform,
                            showFramingGuide: overlay.showFramingGuide,
                            bimanualGuide: isSignLanguageMode,
                            viewSize: viewSize,
                          ),
                        ),
                      ),
                    Positioned(
                      left: AppTokens.spaceS,
                      top: AppTokens.spaceS,
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.68),
                            borderRadius: BorderRadius.circular(
                              AppTokens.radiusPill,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.fiber_manual_record,
                                size: 10,
                                color: Color(0xFF34D399),
                              ),
                              const SizedBox(width: 6),
                              ValueListenableBuilder<GesturePredictionState>(
                                valueListenable:
                                    controller.predictionListenable,
                                builder: (_, predState, __) => Text(
                                  _overlayStatusText(
                                    overlay,
                                    predState.signingPhase,
                                  ),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: AppTokens.spaceS,
                      top: AppTokens.spaceS,
                      child: Wrap(
                        spacing: 6,
                        children: [
                          _OverlayIconButton(
                            icon: overlay.fitMode == PreviewFitMode.contain
                                ? Icons.crop_free_outlined
                                : Icons.fit_screen_outlined,
                            tooltip: overlay.fitMode == PreviewFitMode.contain
                                ? 'Switch to fill preview'
                                : 'Switch to full-frame fit preview',
                            onPressed: controller.togglePreviewFitMode,
                          ),
                          _OverlayIconButton(
                            icon: showLandmarks
                                ? Icons.polyline
                                : Icons.polyline_outlined,
                            tooltip: showLandmarks
                                ? 'Hide hand landmarks'
                                : 'Show hand landmarks',
                            onPressed: onToggleLandmarks,
                          ),
                          if (controller.canSwitchCamera)
                            _OverlayIconButton(
                              icon: Icons.cameraswitch,
                              tooltip: 'Switch front or back camera',
                              onPressed: controller.switchCamera,
                            ),
                          _OverlayIconButton(
                            icon: isFullScreen
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen,
                            tooltip: isFullScreen
                                ? 'Exit full screen preview'
                                : 'Open full screen preview',
                            onPressed: onOpenFullScreen,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
              child: RepaintBoundary(
                child: CameraPreview(camera),
              ),
            );
          },
        ),
      ),
    );
  }

  String _overlayStatusText(
    GestureOverlayState overlay,
    ContinuousSigningPhase phase,
  ) {
    if (controller.isConversationMode) {
      final phaseLabel = switch (phase) {
        ContinuousSigningPhase.signingStarted ||
        ContinuousSigningPhase.signingInProgress =>
          'Signing',
        ContinuousSigningPhase.partialRecognition => 'Recognizing',
        ContinuousSigningPhase.utteranceBoundary => 'Pause',
        ContinuousSigningPhase.finalizedUtterance => 'Finalized',
        ContinuousSigningPhase.uncertain => 'Uncertain',
        ContinuousSigningPhase.idle => 'Ready',
      };
      return 'LIVE · $phaseLabel · ${overlay.handCount}h';
    }
    if (isSignLanguageMode) {
      return 'LIVE · ${overlay.handCount} hand(s) · ${overlay.temporalBufferedFrames}/30';
    }
    if (overlay.handCount == 1) return 'LIVE · 1 hand';
    if (overlay.handCount == 0) return 'LIVE · No hand';
    return 'LIVE · 2 hands (1-hand only)';
  }
}

class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.62),
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tooltip,
          constraints: const BoxConstraints(
            minWidth: AppTokens.minTouchTarget,
            minHeight: AppTokens.minTouchTarget,
          ),
          icon: Icon(icon, color: Colors.white, size: 20),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

class _FullScreenGesturePreview extends StatefulWidget {
  const _FullScreenGesturePreview({
    required this.controller,
    required this.camera,
    required this.showLandmarks,
    required this.isSignLanguageMode,
    required this.onToggleLandmarks,
    required this.onSpeakGeneric,
    required this.onConfirmAndSpeak,
  });

  final GestureMindController controller;
  final CameraController camera;
  final bool showLandmarks;
  final bool isSignLanguageMode;
  final VoidCallback onToggleLandmarks;
  final Future<void> Function(GesturePrediction? prediction) onSpeakGeneric;
  final Future<void> Function() onConfirmAndSpeak;

  @override
  State<_FullScreenGesturePreview> createState() =>
      _FullScreenGesturePreviewState();
}

class _FullScreenGesturePreviewState extends State<_FullScreenGesturePreview> {
  late bool _showLandmarks;

  @override
  void initState() {
    super.initState();
    _showLandmarks = widget.showLandmarks;
    widget.controller.addListener(_handleStatus);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleStatus);
    super.dispose();
  }

  void _handleStatus() {
    if (!mounted) return;
    if (widget.controller.status != GestureMindStatus.running) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _CameraViewport(
              controller: widget.controller,
              camera: widget.camera,
              showLandmarks: _showLandmarks,
              isSignLanguageMode: widget.isSignLanguageMode,
              isFullScreen: true,
              onToggleLandmarks: () {
                setState(() => _showLandmarks = !_showLandmarks);
                widget.onToggleLandmarks();
              },
              onOpenFullScreen: () => Navigator.of(context).pop(),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: ValueListenableBuilder<GesturePredictionState>(
                valueListenable: widget.controller.predictionListenable,
                builder: (_, predState, __) {
                  if (widget.controller.isConversationMode) {
                    final sub = predState.liveSubtitle;
                    final subtitleText = sub.hasText
                        ? sub.englishText
                        : (sub.status == SubtitleStatus.unavailable
                            ? 'Continuous ISL-to-English model not bundled yet.'
                            : 'Waiting for ISL signing…');
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius:
                            BorderRadius.circular(AppTokens.radiusCard),
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 460),
                            child: Text(
                              subtitleText,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (sub.hasText &&
                                  sub.status != SubtitleStatus.uncertain)
                                PrimaryAction(
                                  label: 'Confirm & Speak',
                                  icon: Icons.check,
                                  onPressed: () =>
                                      widget.controller.confirmCurrentSubtitle(
                                    speak: true,
                                  ),
                                ),
                              SecondaryAction(
                                label: 'Exit full screen',
                                icon: Icons.fullscreen_exit,
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }
                  final pred = predState.prediction;
                  final candidateRecord = predState.pendingCandidateRecord;
                  final candidate = candidateRecord?.formattedLabel ??
                      predState.pendingCandidate;
                  final label = pred == null
                      ? 'Waiting for hand…'
                      : pred.unknown
                          ? 'No active sign / Unknown'
                          : GestureMindController.formatSignLabel(pred.label);
                  final confText = pred == null
                      ? ''
                      : ' · ${(pred.confidence * 100).toStringAsFixed(0)}%';
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(AppTokens.radiusCard),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          '$label$confText',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (widget.isSignLanguageMode && candidate != null)
                              PrimaryAction(
                                label: 'Confirm "$candidate" & Speak',
                                icon: Icons.check,
                                onPressed: () =>
                                    unawaited(widget.onConfirmAndSpeak()),
                              )
                            else if (!widget.isSignLanguageMode &&
                                pred != null &&
                                !pred.unknown)
                              PrimaryAction(
                                label: 'Speak',
                                icon: Icons.volume_up,
                                onPressed: () =>
                                    unawaited(widget.onSpeakGeneric(pred)),
                              ),
                            SecondaryAction(
                              label: 'Exit full screen',
                              icon: Icons.fullscreen_exit,
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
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
    this.showFramingGuide = false,
    this.bimanualGuide = false,
    this.viewSize = Size.zero,
  });

  final List<List<NormalizedLandmark>> hands;
  final PreviewTransform transform;
  final bool showFramingGuide;
  final bool bimanualGuide;
  final Size viewSize;

  static const _connections = [
    [0, 1],
    [1, 2],
    [2, 3],
    [3, 4],
    [0, 5],
    [5, 6],
    [6, 7],
    [7, 8],
    [0, 9],
    [9, 10],
    [10, 11],
    [11, 12],
    [0, 13],
    [13, 14],
    [14, 15],
    [15, 16],
    [0, 17],
    [17, 18],
    [18, 19],
    [19, 20],
    [5, 9],
    [9, 13],
    [13, 17],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (showFramingGuide) {
      final effectiveSize = viewSize.isEmpty ? size : viewSize;
      final guide = transform.framingGuideRect(
        effectiveSize,
        bimanual: bimanualGuide,
      );
      final guidePaint = Paint()
        ..color = const Color(0xFF22D3EE).withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(guide, const Radius.circular(14)),
        guidePaint,
      );
    }

    for (var handIdx = 0; handIdx < hands.length; handIdx++) {
      final landmarks = hands[handIdx];
      if (landmarks.length < 21) continue;
      final points = <Offset>[
        for (final lm in landmarks) transform.map(lm.x, lm.y),
      ];
      final lineColor =
          handIdx == 0 ? const Color(0xFF34D399) : const Color(0xFF22D3EE);
      final dotColor =
          handIdx == 0 ? const Color(0xFF7C5CFF) : const Color(0xFFF59E0B);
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
      old.hands != hands ||
      old.transform != transform ||
      old.showFramingGuide != showFramingGuide ||
      old.bimanualGuide != bimanualGuide;
}
