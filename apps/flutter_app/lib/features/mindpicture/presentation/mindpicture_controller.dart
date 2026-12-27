import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/accessibility/voice_feedback.dart';
import '../../biosense/data/biosense_vision_service.dart';
import '../../biosense/domain/biosense_entity.dart';
import '../../biosense/domain/detection_filter.dart';
import '../../gesturemind/data/camera_frame_conversion.dart';
import '../../gesturemind/presentation/preview_transform.dart';
import '../../safepath/data/obstacle_alert_service.dart';
import '../../visualmemory/data/observation.dart';
import '../../visualmemory/data/observation_store.dart';
import '../data/object_detection.dart';
import '../data/ocr_text_service.dart';
import '../data/open_vocab_vision.dart';
import '../domain/visual_assist_analyzers.dart';

enum MindPictureStatus { idle, initializing, ready, analyzing, result, error, unsupported }

enum MindPictureAction { initialize, capture, analyzeFile }

enum VisionAssistMode { everything, readBookText, objectsOnly }

class _PendingBoxFrameMeta {
  const _PendingBoxFrameMeta({
    required this.rawWidth,
    required this.rawHeight,
    required this.rotationDegrees,
    required this.mirror,
    required this.dispatchedAt,
  });

  final int rawWidth;
  final int rawHeight;
  final int rotationDegrees;
  final bool mirror;
  final DateTime dispatchedAt;
}

class MindPictureController extends ChangeNotifier {
  MindPictureController({
    ObjectDetectorService? detector,
    ImageCapture? capture,
    this.imageWidth = 640,
    this.imageHeight = 480,
    Duration operationTimeout = const Duration(seconds: 15),
    OpenVocabEmbeddingService? openVocab,
    OpenVocabIndex? vocabIndex,
    Future<OpenVocabIndex?> Function()? vocabLoader,
    PersonalObjectMemoryStore? personalMemory,
    BioSenseLiveDetector? liveDetector,
    TextOcrService? ocrService,
    VisionAssistMode initialAssistMode = VisionAssistMode.everything,
    DateTime Function()? clock,
    bool? autoSpeakEnabled,
    ObservationStore? observationStore,
    ObstacleAlertService? alertService,
  })  : _detector = detector ?? MediaPipeObjectDetectorService(),
        _capture = capture ?? CameraImageCapture(),
        _operationTimeout = operationTimeout,
        _openVocab = openVocab ??
            ((capture == null || capture is LiveStreamImageCapture) &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? MethodChannelOpenVocabService()
                : null),
        _openVocabInjected = openVocab != null,
        _vocabIndex = vocabIndex,
        _vocabLoader = vocabLoader ?? OpenVocabIndex.loadDefault,
        _vocabLoaderInjected = vocabLoader != null,
        _personalMemory = personalMemory ?? PreferencesPersonalObjectStore(),
        _personalMemoryInjected = personalMemory != null,
        _liveDetector = liveDetector ??
            ((capture == null || capture is LiveStreamImageCapture) &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? MediaPipeBioSenseLiveDetector(
                    maxResults: 10,
                    scoreThreshold: 0.30,
                  )
                : null),
        _ocrService = ocrService ??
            (detector == null &&
                    capture == null &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? MethodChannelTextOcrService()
                : null),
        _ocrServiceInjected = ocrService != null,
        _observationStore = observationStore,
        _alertService = alertService ??
            (detector == null &&
                    capture == null &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? MethodChannelObstacleAlertService()
                : null),
        _alertServiceInjected = alertService != null,
        _assistMode = initialAssistMode,
        _clock = clock ?? DateTime.now {
    _autoSpeakEnabled = autoSpeakEnabled ?? (_capture is LiveStreamImageCapture);
    try {
      _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    } catch (_) {
      // Allow constructing without WidgetsBinding in headless unit tests.
    }
  }

  static const Duration liveBoxInterval = Duration(milliseconds: 300);
  static const Duration liveClipInterval = Duration(milliseconds: 650);
  static const Duration liveLightColorInterval = Duration(milliseconds: 900);
  static const Duration liveOcrInterval = Duration(milliseconds: 1300);
  static const Duration liveOcrBookInterval = Duration(milliseconds: 850);
  static const Duration autoSpeakCooldown = Duration(milliseconds: 3500);
  static const Duration findTargetAlertCooldown = Duration(milliseconds: 2500);

  final ObjectDetectorService _detector;
  final ImageCapture _capture;
  final Duration _operationTimeout;
  final OpenVocabEmbeddingService? _openVocab;
  final bool _openVocabInjected;
  OpenVocabIndex? _vocabIndex;
  final Future<OpenVocabIndex?> Function() _vocabLoader;
  final bool _vocabLoaderInjected;
  final PersonalObjectMemoryStore _personalMemory;
  final bool _personalMemoryInjected;
  final BioSenseLiveDetector? _liveDetector;
  final TextOcrService? _ocrService;
  final bool _ocrServiceInjected;
  final ObservationStore? _observationStore;
  final ObstacleAlertService? _alertService;
  final bool _alertServiceInjected;
  final DateTime Function() _clock;
  AppLifecycleListener? _lifecycleListener;

  /// Actual pixel dimensions of the captured image or upright live preview,
  /// used for overlay scaling and coarse left/middle/right position descriptions.
  int imageWidth;
  int imageHeight;

  MindPictureStatus status = MindPictureStatus.idle;
  String? errorMessage;
  String? errorCode;
  MindPictureAction? lastFailedAction;
  String? imagePath;
  List<DetectedObject> detections = const [];
  List<DetectedObject> liveBoxDetections = const [];
  List<OpenVocabMatch> liveOpenVocabMatches = const [];
  List<OpenVocabMatch> openVocabMatches = const [];
  List<double>? lastImageEmbedding;
  TextOcrResult? latestOcr;
  OcrImportantHighlights? latestOcrHighlights;
  LightAndColorResult? latestLightAndColor;
  TrafficSignalAdvisory? latestCrosswalk;
  String? findTargetLabel;
  String? findTargetLastSeenNote;
  bool findTargetSpottedNow = false;
  String? findTargetDirectionCue;

  Size? frameSize;
  int frameRotation = 0;
  bool frameMirrored = false;

  VisionAssistMode _assistMode;
  bool _disposed = false;
  bool _isInitialized = false;
  bool _detectorInitialized = false;
  bool _ownsCurrentImage = false;
  bool _isLiveStreaming = false;
  bool _resumeLiveAfterClear = false;
  bool _liveDetectorAvailable = false;
  bool _autoSpeakEnabled = false;
  bool _boxBusy = false;
  bool _clipBusy = false;
  bool _ocrBusy = false;
  String? _lastAnalyzedFilePath;
  int _generation = 0;
  Timer? _activeTimer;

  StreamSubscription<DetectionResult>? _liveResultsSub;
  final List<_PendingBoxFrameMeta> _pendingBoxMeta = [];
  final Stopwatch _liveFrameStopwatch = Stopwatch();
  int _lastBoxTimestampMs = -1;
  DateTime? _lastBoxDispatchedAt;
  DateTime? _lastClipDispatchedAt;
  DateTime? _lastLightColorAt;
  DateTime? _lastOcrDispatchedAt;
  int _emptyOcrStreak = 0;
  DateTime? _lastSpokenAt;
  String? _lastSpokenSignature;
  DateTime? _lastFindAlertAt;
  String? _lastFindAlertKey;
  int _findTargetToken = 0;

  List<DetectedObject> _boxedDetections = const [];
  List<PersonalObjectEntry> _personalObjects = const [];

  LiveStreamImageCapture? get _liveCapture {
    final capture = _capture;
    return capture is LiveStreamImageCapture
        ? capture as LiveStreamImageCapture
        : null;
  }

  Object? get previewController => _capture.previewController;
  bool get hasResult => detections.isNotEmpty;
  bool get hasCaptured => imagePath != null && status == MindPictureStatus.result;
  VisionAssistMode get assistMode => _assistMode;
  bool get hasReadableText => latestOcr?.hasReadableText ?? false;

  bool get supportsLiveStream => _capture is LiveStreamImageCapture;
  bool get isLiveStreaming => _isLiveStreaming;
  bool get isLiveMode => _isLiveStreaming;
  bool get canSwitchCamera =>
      _capture is LiveStreamImageCapture &&
      (_capture as LiveStreamImageCapture).canSwitchCamera;
  bool get isFrontCamera =>
      _capture is LiveStreamImageCapture &&
      (_capture as LiveStreamImageCapture).isFrontCamera;
  bool get autoSpeakEnabled => _autoSpeakEnabled;
  List<PersonalObjectEntry> get personalObjects =>
      List<PersonalObjectEntry>.unmodifiable(_personalObjects);
  bool get canTeachCurrentObject =>
      lastImageEmbedding != null && lastImageEmbedding!.isNotEmpty;
  List<DetectedObject> get boxedDetections =>
      List<DetectedObject>.unmodifiable(_boxedDetections);

  void setAssistMode(VisionAssistMode mode) {
    if (_disposed || _assistMode == mode) return;
    _assistMode = mode;
    _lastSpokenSignature = null;
    if (mode == VisionAssistMode.objectsOnly) {
      _setOcrResult(null);
      _emptyOcrStreak = 0;
    }
    notifyListeners();
  }

  /// Sets or clears the active Find-My-Item target label, checking live/still
  /// detections immediately and falling back to saved VisualMemory notes.
  Future<void> setFindTarget(String? rawTarget) async {
    if (_disposed) return;
    final token = ++_findTargetToken;
    final trimmed = rawTarget?.trim() ?? '';
    if (trimmed.isEmpty) {
      findTargetLabel = null;
      findTargetLastSeenNote = null;
      findTargetSpottedNow = false;
      findTargetDirectionCue = null;
      _lastFindAlertAt = null;
      _lastFindAlertKey = null;
      notifyListeners();
      return;
    }

    // Natural "describe/identify everything" requests.
    final lower = trimmed.toLowerCase();
    final describeRequest = lower == 'everything' ||
        lower == 'all' ||
        lower == 'surroundings' ||
        lower == 'what do you see' ||
        lower == 'what is around me' ||
        lower == 'what is in front of me' ||
        lower == 'describe' ||
        lower == 'describe everything' ||
        lower == 'identify everything' ||
        lower == 'identify all' ||
        lower == 'what can you see';
    if (describeRequest) {
      findTargetLabel = null;
      findTargetLastSeenNote = null;
      findTargetSpottedNow = false;
      findTargetDirectionCue = null;
      notifyListeners();
      await AppVoice.speakNow(voiceDescription());
      return;
    }

    // Normalize natural queries like "identify chair", "find a bottle", "where is my phone".
    var normalizedTarget = trimmed;
    final prefixes = [
      'identify ', 'find ', 'where is ', 'where are ', 'look for ',
      'search for ', 'can you see ', 'do you see ', 'is there ', 'is there a ',
      'is there an ', 'spot ', 'locate ', 'detect ',
    ];
    final lowerNorm = normalizedTarget.toLowerCase();
    for (final p in prefixes) {
      if (lowerNorm.startsWith(p)) {
        normalizedTarget = normalizedTarget.substring(p.length).trim();
        break;
      }
    }
    normalizedTarget = normalizedTarget.replaceAll(RegExp(r'^(a|an|the|my)\s+', caseSensitive: false), '').trim();
    if (normalizedTarget.isEmpty) normalizedTarget = trimmed;

    findTargetLabel = normalizedTarget;
    findTargetLastSeenNote = null;
    findTargetSpottedNow = false;
    findTargetDirectionCue = null;
    _lastFindAlertAt = null;
    _lastFindAlertKey = null;

    _evaluateFindTarget();
    notifyListeners();

    // Give immediate spoken feedback so the blind user knows the result.
    if (findTargetSpottedNow && findTargetDirectionCue != null) {
      await AppVoice.speakNow(findTargetDirectionCue!);
    } else {
      final visible = _visibleLabelSummary();
      final hint = visible.isEmpty
          ? 'I do not see $normalizedTarget right now. Keep scanning and I will alert you when I spot it.'
          : 'I do not see $normalizedTarget right now. I can currently see $visible. Keep scanning and I will alert you when I spot it.';
      await AppVoice.speakNow(hint);
    }

    final lastObservation = await _findLatestObservation(trimmed);
    if (_disposed || token != _findTargetToken) return;

    if (lastObservation != null) {
      final age = _formatRelativeAge(_clock().difference(lastObservation.createdAt));
      findTargetLastSeenNote =
          'Not spotted in camera yet. Last saved in VisualMemory: '
          '${lastObservation.relativePosition} ($age).';
    } else {
      findTargetLastSeenNote =
          'Not spotted in camera yet. No saved location in VisualMemory.';
    }
    notifyListeners();
  }

  String _visibleLabelSummary() {
    final labels = <String>[];
    final seen = <String>{};
    for (final d in detections) {
      final n = _normalizeLabel(d.label);
      if (n.isEmpty || !seen.add(n)) continue;
      labels.add(d.label);
      if (labels.length >= 6) break;
    }
    if (labels.isEmpty) return '';
    if (labels.length == 1) return labels.first;
    if (labels.length == 2) return '${labels[0]} and ${labels[1]}';
    return '${labels.sublist(0, labels.length - 1).join(', ')}, and ${labels.last}';
  }

  Future<Observation?> _findLatestObservation(String target) async {
    try {
      final store = _observationStore ??
          PreferencesObservationStore(await SharedPreferences.getInstance());
      final all = await store.load();
      if (all.isEmpty) return null;
      final targetLower = target.toLowerCase();

      Observation? bestExact;
      Observation? bestPartial;
      for (final item in all) {
        final nameLower = item.objectName.trim().toLowerCase();
        if (nameLower.isEmpty) continue;
        if (nameLower == targetLower) {
          if (bestExact == null || item.createdAt.isAfter(bestExact.createdAt)) {
            bestExact = item;
          }
        } else if (nameLower.contains(targetLower) ||
            (nameLower.length >= 3 && targetLower.contains(nameLower))) {
          if (bestPartial == null ||
              item.createdAt.isAfter(bestPartial.createdAt)) {
            bestPartial = item;
          }
        }
      }
      return bestExact ?? bestPartial;
    } catch (_) {
      return null;
    }
  }

  static String _formatRelativeAge(Duration diff) {
    if (diff.isNegative || diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  /// Concise readout of the latest live center light level and color name.
  String lightAndColorSummary() {
    final light = latestLightAndColor;
    if (light == null) {
      return 'No light and color reading is available yet.';
    }
    return '${light.colorName} center · ${light.lightCue}.';
  }

  /// Returns OCR speech text with high-priority expiry/dosage/price/banknote
  /// highlights prepended when present.
  String ocrSpeechText([TextOcrResult? ocr]) {
    final target = ocr ?? latestOcr;
    if (target == null || !target.hasReadableText) return '';
    final highlights = (identical(target, latestOcr) && latestOcrHighlights != null)
        ? latestOcrHighlights!
        : OcrHighlightsExtractor.extract(target.text);
    if (!highlights.hasHighlights) return target.cleanSpeechText;
    return '${highlights.spokenHighlightsSummary} ${target.cleanSpeechText}';
  }

  @visibleForTesting
  void setLightAndColorForTest(LightAndColorResult? result) {
    if (_disposed) return;
    latestLightAndColor = result;
    _rebuildCrosswalkAdvisory();
    notifyListeners();
  }

  @visibleForTesting
  void setCrosswalkAdvisoryForTest(TrafficSignalAdvisory? advisory) {
    if (_disposed) return;
    latestCrosswalk = advisory;
    notifyListeners();
  }

  void setAutoSpeak(bool value) {
    if (_disposed || _autoSpeakEnabled == value) return;
    _autoSpeakEnabled = value;
    if (!value) {
      unawaited(AppVoice.stop());
    }
    notifyListeners();
  }

  Future<void> initialize() async {
    if (_disposed) return;
    if (status == MindPictureStatus.initializing ||
        status == MindPictureStatus.analyzing) {
      return;
    }
    if (_isInitialized &&
        (status == MindPictureStatus.ready || status == MindPictureStatus.result)) {
      return;
    }

    final generation = ++_generation;
    _isInitialized = false;
    _detectorInitialized = false;
    _isLiveStreaming = false;
    status = MindPictureStatus.initializing;
    errorMessage = null;
    errorCode = null;
    lastFailedAction = null;
    notifyListeners();

    try {
      await _withTimeout(_detector.initialize(), generation);
      if (_disposed || generation != _generation) {
        await _safeDisposeResources();
        return;
      }
      _detectorInitialized = true;
      await _withTimeout(_capture.initialize(), generation);
      if (_disposed || generation != _generation) {
        await _safeDisposeResources();
        _detectorInitialized = false;
        return;
      }
      _isInitialized = true;

      await _initializeAuxiliaryPipelines(generation);
      if (_disposed || generation != _generation) {
        await _safeDisposeResources();
        _isInitialized = false;
        _detectorInitialized = false;
        return;
      }

      status = MindPictureStatus.ready;
      if (_capture is LiveStreamImageCapture) {
        _syncFrameOrientationFromCapture();
        await _startLiveStreamInternal(generation);
      }
    } catch (error) {
      await _safeDisposeResources();
      _isInitialized = false;
      _detectorInitialized = false;
      _isLiveStreaming = false;
      if (_disposed || generation != _generation) return;
      _setError(error, MindPictureAction.initialize);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  Future<void> _initializeAuxiliaryPipelines(int generation) async {
    if (_openVocabInjected && _openVocab != null) {
      try {
        await _openVocab.initialize();
      } catch (_) {
        // Open-vocab inference is optional and degrades gracefully if unbundled.
      }
      if (_disposed || generation != _generation) return;
    }

    if (_vocabLoaderInjected && _vocabIndex == null) {
      try {
        _vocabIndex = await _vocabLoader();
      } catch (_) {
        _vocabIndex = null;
      }
      if (_disposed || generation != _generation) return;
    }

    if (_personalMemoryInjected) {
      try {
        _personalObjects = await _personalMemory.load();
      } catch (_) {
        _personalObjects = const [];
      }
      if (_disposed || generation != _generation) return;
    }

    if (_openVocab != null &&
        (!_openVocabInjected ||
            (_vocabIndex == null && !_vocabLoaderInjected) ||
            !_personalMemoryInjected)) {
      unawaited(_warmUpOpenVocab(generation));
    }

    if (_ocrServiceInjected && _ocrService != null) {
      try {
        await _ocrService.initialize();
      } catch (_) {
        // OCR is optional and degrades gracefully if unavailable.
      }
      if (_disposed || generation != _generation) return;
    } else if (_ocrService != null) {
      unawaited(_warmUpOcr(generation));
    }

    final liveDetector = _liveDetector;
    if (liveDetector != null) {
      try {
        await liveDetector.initialize(runningMode: RunningMode.liveStream);
        if (_disposed || generation != _generation) return;
        _liveDetectorAvailable = true;
        await _liveResultsSub?.cancel();
        _liveResultsSub = liveDetector.results.listen(
          (result) => _onLiveBoxResult(result, generation: generation),
          onError: (_) {
            _boxBusy = false;
          },
        );
      } catch (_) {
        _liveDetectorAvailable = false;
      }
    }
  }

  Future<void> _warmUpOpenVocab(int generation) async {
    final openVocab = _openVocab;
    if (openVocab == null) return;
    if (!_openVocabInjected) {
      try {
        await openVocab.initialize();
      } catch (_) {}
      if (_disposed || generation != _generation) return;
    }
    if (_vocabIndex == null && !_vocabLoaderInjected) {
      try {
        _vocabIndex = await _vocabLoader();
      } catch (_) {
        _vocabIndex = null;
      }
      if (_disposed || generation != _generation) return;
    }
    if (!_personalMemoryInjected) {
      try {
        _personalObjects = await _personalMemory.load();
      } catch (_) {
        _personalObjects = const [];
      }
      if (_disposed || generation != _generation) return;
      if (_personalObjects.isNotEmpty) {
        notifyListeners();
      }
    }
  }

  Future<void> _warmUpOcr(int generation) async {
    final ocrService = _ocrService;
    if (ocrService == null) return;
    try {
      await ocrService.initialize();
    } catch (_) {}
    if (_disposed || generation != _generation) return;
  }

  void _syncFrameOrientationFromCapture() {
    final capture = _liveCapture;
    if (capture == null) return;
    final isFront = capture.isFrontCamera;
    frameRotation = uprightRotationDegrees(
      sensorOrientation: capture.sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: capture.deviceOrientation,
    );
    frameMirrored = previewIsMirrored(isFrontCamera: isFront);
  }

  Future<void> _startLiveStreamInternal(int generation) async {
    final capture = _liveCapture;
    if (capture == null) return;
    if (_disposed || generation != _generation) return;
    _boxBusy = false;
    _clipBusy = false;
    _ocrBusy = false;
    _pendingBoxMeta.clear();
    _lastBoxDispatchedAt = null;
    _lastClipDispatchedAt = null;
    _lastLightColorAt = null;
    _lastOcrDispatchedAt = null;
    _emptyOcrStreak = 0;
    if (!_liveFrameStopwatch.isRunning) {
      _liveFrameStopwatch.start();
    }
    _syncFrameOrientationFromCapture();
    try {
      await capture.startImageStream(_onLiveFrame);
      if (!_disposed && generation == _generation) {
        _isLiveStreaming = true;
      } else {
        await capture.stopImageStream();
      }
    } catch (_) {
      _isLiveStreaming = false;
    }
  }

  Future<void> stopLiveStream() async {
    if (_disposed) return;
    final capture = _liveCapture;
    if (capture == null) return;
    _isLiveStreaming = false;
    _boxBusy = false;
    _clipBusy = false;
    _ocrBusy = false;
    _pendingBoxMeta.clear();
    try {
      await capture.stopImageStream();
    } catch (_) {
      // Best-effort stream stop.
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> toggleLiveStream() async {
    if (_disposed || _capture is! LiveStreamImageCapture) return;
    if (status == MindPictureStatus.initializing ||
        status == MindPictureStatus.analyzing) {
      return;
    }
    if (!_isInitialized) {
      await initialize();
      return;
    }
    if (_isLiveStreaming) {
      _resumeLiveAfterClear = false;
      await stopLiveStream();
      return;
    }
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    imagePath = null;
    _lastAnalyzedFilePath = null;
    status = MindPictureStatus.ready;
    await _startLiveStreamInternal(_generation);
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> switchCamera() async {
    if (_disposed || !canSwitchCamera) return;
    if (status == MindPictureStatus.initializing ||
        status == MindPictureStatus.analyzing) {
      return;
    }
    final liveCapture = _capture as LiveStreamImageCapture;
    final shouldStreamAfter = _isLiveStreaming || !hasCaptured;
    final generation = ++_generation;

    _isLiveStreaming = false;
    _boxBusy = false;
    _clipBusy = false;
    _ocrBusy = false;
    _pendingBoxMeta.clear();
    _lastBoxDispatchedAt = null;
    _lastClipDispatchedAt = null;
    _lastLightColorAt = null;
    _lastOcrDispatchedAt = null;
    _emptyOcrStreak = 0;
    _lastSpokenSignature = null;
    liveBoxDetections = const [];
    liveOpenVocabMatches = const [];
    openVocabMatches = const [];
    _boxedDetections = const [];
    detections = const [];
    _setOcrResult(null);
    latestLightAndColor = null;
    latestCrosswalk = null;
    findTargetSpottedNow = false;
    findTargetDirectionCue = null;
    notifyListeners();

    try {
      await liveCapture.stopImageStream();
    } catch (_) {
      // Best-effort stream stop before switching lens.
    }

    try {
      await _withTimeout(liveCapture.switchCamera(), generation);
      if (_disposed || generation != _generation) return;
      _syncFrameOrientationFromCapture();
      if (shouldStreamAfter && !hasCaptured) {
        await _startLiveStreamInternal(generation);
      }
    } catch (error) {
      if (_disposed || generation != _generation) return;
      _setError(error, MindPictureAction.initialize);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  Future<void> captureAndAnalyze() async {
    if (_disposed) return;
    if (status != MindPictureStatus.ready && status != MindPictureStatus.result) {
      return;
    }

    final generation = ++_generation;
    final capture = _liveCapture;
    if (capture != null) {
      _resumeLiveAfterClear = _isLiveStreaming;
      _isLiveStreaming = false;
      _boxBusy = false;
      _clipBusy = false;
      _ocrBusy = false;
      _emptyOcrStreak = 0;
      _pendingBoxMeta.clear();
      try {
        await capture.stopImageStream();
      } catch (_) {
        // Best-effort stream stop before still picture capture.
      }
      if (_disposed || generation != _generation) return;
    }

    status = MindPictureStatus.analyzing;
    errorMessage = null;
    errorCode = null;
    lastFailedAction = null;
    notifyListeners();

    String? capturedPath;
    try {
      final path = await _withTimeout(_capture.capture(), generation);
      capturedPath = path;
      if (_disposed || generation != _generation) {
        _deleteTempFile(capturedPath);
        return;
      }
      final result = await _withTimeout(_detector.detect(path), generation);
      if (_disposed || generation != _generation) {
        _deleteTempFile(capturedPath);
        return;
      }

      if (result.imageWidth > 0) imageWidth = result.imageWidth;
      if (result.imageHeight > 0) imageHeight = result.imageHeight;

      List<OpenVocabMatch> ovMatches = const [];
      if (_openVocab != null) {
        try {
          final emb = await _openVocab.embedFile(path);
          if (_disposed || generation != _generation) {
            _deleteTempFile(capturedPath);
            return;
          }
          if (emb != null && emb.isNotEmpty) {
            lastImageEmbedding = emb;
            ovMatches = _matchEmbedding(emb);
          }
        } catch (_) {
          // Best-effort open-vocab enrichment.
        }
      }

      TextOcrResult? ocrResult;
      if (_ocrService != null && _assistMode != VisionAssistMode.objectsOnly) {
        try {
          ocrResult = await _ocrService.recognizeFile(path);
          if (_disposed || generation != _generation) {
            _deleteTempFile(capturedPath);
            return;
          }
        } catch (_) {
          // Best-effort offline OCR enrichment.
        }
      }

      final previousPath = imagePath;
      final wasOwned = _ownsCurrentImage;
      imagePath = capturedPath;
      _ownsCurrentImage = true;
      capturedPath = null;
      if (wasOwned && previousPath != null && previousPath != imagePath) {
        _deleteTempFile(previousPath);
      }

      _boxedDetections = List<DetectedObject>.unmodifiable(result.objects);
      openVocabMatches = ovMatches;
      _setOcrResult(ocrResult);
      detections = _mergeDetections(
        boxed: _boxedDetections,
        openVocab: ovMatches,
        width: imageWidth,
        height: imageHeight,
      );
      _rebuildCrosswalkAdvisory();
      _evaluateFindTarget();
      status = MindPictureStatus.result;
    } catch (error) {
      _deleteTempFile(capturedPath);
      if (_disposed || generation != _generation) return;
      _setError(error, MindPictureAction.capture);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  /// Analyses an existing local image file without treating it as a temporary
  /// camera capture (never deleted by controller cleanup).
  Future<void> analyzeImageFile(String path) async {
    if (_disposed) return;
    if (status == MindPictureStatus.initializing ||
        status == MindPictureStatus.analyzing) {
      return;
    }
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;

    final generation = ++_generation;
    if (_capture is LiveStreamImageCapture && _isLiveStreaming) {
      _resumeLiveAfterClear = true;
      _isLiveStreaming = false;
      try {
        await (_capture as LiveStreamImageCapture).stopImageStream();
      } catch (_) {}
      if (_disposed || generation != _generation) return;
    }

    status = MindPictureStatus.analyzing;
    errorMessage = null;
    errorCode = null;
    lastFailedAction = null;
    _lastAnalyzedFilePath = trimmed;
    notifyListeners();

    try {
      if (!_detectorInitialized) {
        await _withTimeout(_detector.initialize(), generation);
        if (_disposed || generation != _generation) return;
        _detectorInitialized = true;
      }
      final result = await _withTimeout(_detector.detect(trimmed), generation);
      if (_disposed || generation != _generation) return;

      if (result.imageWidth > 0) imageWidth = result.imageWidth;
      if (result.imageHeight > 0) imageHeight = result.imageHeight;

      List<OpenVocabMatch> ovMatches = const [];
      if (_openVocab != null) {
        try {
          await _openVocab.initialize();
          _vocabIndex ??= await _vocabLoader();
          _personalObjects = await _personalMemory.load();
          final emb = await _openVocab.embedFile(trimmed);
          if (_disposed || generation != _generation) return;
          if (emb != null && emb.isNotEmpty) {
            lastImageEmbedding = emb;
            ovMatches = _matchEmbedding(emb);
          }
        } catch (_) {
          // Best-effort open-vocab enrichment.
        }
      }

      TextOcrResult? ocrResult;
      if (_ocrService != null && _assistMode != VisionAssistMode.objectsOnly) {
        try {
          await _ocrService.initialize();
          ocrResult = await _ocrService.recognizeFile(trimmed);
          if (_disposed || generation != _generation) return;
        } catch (_) {
          // Best-effort offline OCR enrichment.
        }
      }

      final previousPath = imagePath;
      final wasOwned = _ownsCurrentImage;
      imagePath = trimmed;
      _ownsCurrentImage = false;
      if (wasOwned && previousPath != null && previousPath != imagePath) {
        _deleteTempFile(previousPath);
      }

      _boxedDetections = List<DetectedObject>.unmodifiable(result.objects);
      openVocabMatches = ovMatches;
      _setOcrResult(ocrResult);
      detections = _mergeDetections(
        boxed: _boxedDetections,
        openVocab: ovMatches,
        width: imageWidth,
        height: imageHeight,
      );
      _rebuildCrosswalkAdvisory();
      _evaluateFindTarget();
      status = MindPictureStatus.result;
    } catch (error) {
      if (_disposed || generation != _generation) return;
      _setError(error, MindPictureAction.analyzeFile);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  Future<void> retryLastFailedAction() async {
    if (_disposed) return;
    if (lastFailedAction == MindPictureAction.capture && _isInitialized) {
      status = imagePath != null ? MindPictureStatus.result : MindPictureStatus.ready;
      await captureAndAnalyze();
      return;
    }
    if (lastFailedAction == MindPictureAction.analyzeFile &&
        _lastAnalyzedFilePath != null) {
      status = imagePath != null
          ? MindPictureStatus.result
          : (_isInitialized ? MindPictureStatus.ready : MindPictureStatus.idle);
      await analyzeImageFile(_lastAnalyzedFilePath!);
      return;
    }
    await initialize();
  }

  void clear() {
    if (_disposed) return;
    if (status == MindPictureStatus.analyzing ||
        status == MindPictureStatus.initializing) {
      return;
    }
    final generation = ++_generation;
    _cancelActiveTimer();
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    _lastAnalyzedFilePath = null;
    imagePath = null;
    _boxedDetections = const [];
    liveBoxDetections = const [];
    liveOpenVocabMatches = const [];
    openVocabMatches = const [];
    detections = const [];
    _setOcrResult(null);
    latestLightAndColor = null;
    _lastLightColorAt = null;
    latestCrosswalk = null;
    findTargetSpottedNow = false;
    findTargetDirectionCue = null;
    _emptyOcrStreak = 0;
    errorMessage = null;
    errorCode = null;
    lastFailedAction = null;
    _lastSpokenSignature = null;
    status = _isInitialized ? MindPictureStatus.ready : MindPictureStatus.idle;
    notifyListeners();

    if (_isInitialized &&
        _capture is LiveStreamImageCapture &&
        _resumeLiveAfterClear &&
        !_isLiveStreaming) {
      _resumeLiveAfterClear = false;
      unawaited(
        _startLiveStreamInternal(generation).then((_) {
          if (!_disposed && generation == _generation) {
            notifyListeners();
          }
        }),
      );
    }
  }

  /// Teaches MindPicture a custom personal object label using the latest camera
  /// or captured image embedding, persisted offline in [PersonalObjectMemoryStore].
  Future<bool> teachCurrentObject(String label) async {
    if (_disposed) return false;
    final trimmed = label.trim();
    if (trimmed.isEmpty) return false;

    var embedding = lastImageEmbedding;
    if ((embedding == null || embedding.isEmpty) &&
        imagePath != null &&
        _openVocab != null) {
      try {
        embedding = await _openVocab.embedFile(imagePath!);
      } catch (_) {
        embedding = null;
      }
    }
    if (embedding == null || embedding.isEmpty) return false;
    final normalized = l2Normalize(embedding);
    if (normalized == null) return false;

    final entry = PersonalObjectEntry(
      id: _clock().microsecondsSinceEpoch.toString(),
      label: trimmed,
      embedding: normalized,
      createdAt: _clock(),
    );
    final updated = <PersonalObjectEntry>[
      entry,
      for (final existing in _personalObjects)
        if (existing.label.trim().toLowerCase() != trimmed.toLowerCase())
          existing,
    ];
    _personalObjects = List<PersonalObjectEntry>.unmodifiable(updated);
    try {
      await _personalMemory.save(_personalObjects);
    } catch (_) {
      return false;
    }

    lastImageEmbedding = normalized;
    final matched = _matchEmbedding(normalized);
    if (hasCaptured) {
      openVocabMatches = matched;
      detections = _mergeDetections(
        boxed: _boxedDetections,
        openVocab: matched,
        width: imageWidth,
        height: imageHeight,
      );
      _rebuildCrosswalkAdvisory();
      _evaluateFindTarget();
    } else if (_isLiveStreaming) {
      liveOpenVocabMatches = matched;
      _rebuildLiveMergedState();
    }
    if (!_disposed) {
      notifyListeners();
    }
    return true;
  }

  Future<void> removePersonalObject(String id) async {
    if (_disposed) return;
    final updated = [
      for (final item in _personalObjects)
        if (item.id != id) item,
    ];
    if (updated.length == _personalObjects.length) return;
    _personalObjects = List<PersonalObjectEntry>.unmodifiable(updated);
    try {
      await _personalMemory.save(_personalObjects);
    } catch (_) {
      // Keep in-memory state consistent even if persistence fails.
    }

    final emb = lastImageEmbedding;
    if (emb != null && emb.isNotEmpty) {
      final matched = _matchEmbedding(emb);
      if (hasCaptured) {
        openVocabMatches = matched;
        detections = _mergeDetections(
          boxed: _boxedDetections,
          openVocab: matched,
          width: imageWidth,
          height: imageHeight,
        );
        _rebuildCrosswalkAdvisory();
        _evaluateFindTarget();
      } else if (_isLiveStreaming) {
        liveOpenVocabMatches = matched;
        _rebuildLiveMergedState();
      }
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  @visibleForTesting
  void processLiveFrameForTest(CameraImage image) => _onLiveFrame(image);

  @visibleForTesting
  void processLiveBoxResultForTest(
    DetectionResult result, {
    int rotationDegrees = 0,
    bool mirror = false,
  }) {
    _pendingBoxMeta.add(
      _PendingBoxFrameMeta(
        rawWidth: result.imageWidth,
        rawHeight: result.imageHeight,
        rotationDegrees: rotationDegrees,
        mirror: mirror,
        dispatchedAt: _clock(),
      ),
    );
    _onLiveBoxResult(result, generation: _generation);
  }

  void _onLiveFrame(CameraImage image) {
    if (_disposed || !_isLiveStreaming || hasCaptured) return;
    if (status != MindPictureStatus.ready && status != MindPictureStatus.result) {
      return;
    }
    final capture = _liveCapture;
    if (capture == null) return;

    final isFront = capture.isFrontCamera;
    final rotation = uprightRotationDegrees(
      sensorOrientation: capture.sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: capture.deviceOrientation,
    );
    final mirrored = previewIsMirrored(isFrontCamera: isFront);
    final quarterTurns = ((rotation ~/ 90) % 4 + 4) % 4;
    final uprightW = quarterTurns.isOdd ? image.height : image.width;
    final uprightH = quarterTurns.isOdd ? image.width : image.height;

    frameSize = Size(image.width.toDouble(), image.height.toDouble());
    frameRotation = rotation;
    frameMirrored = mirrored;
    if (uprightW > 0 && uprightH > 0) {
      imageWidth = uprightW;
      imageHeight = uprightH;
    }

    final now = _clock();

    final runObjectPipelines = _assistMode != VisionAssistMode.readBookText;

    // Recover if a native MediaPipe callback stalled > 2s.
    if (_boxBusy &&
        _lastBoxDispatchedAt != null &&
        now.difference(_lastBoxDispatchedAt!) >= const Duration(seconds: 2)) {
      _boxBusy = false;
      _pendingBoxMeta.clear();
    }

    // 1. Throttled MediaPipe COCO live box detector (~300 ms).
    final liveDetector = _liveDetector;
    if (runObjectPipelines &&
        liveDetector != null &&
        _liveDetectorAvailable &&
        !_boxBusy &&
        (_lastBoxDispatchedAt == null ||
            now.difference(_lastBoxDispatchedAt!) >= liveBoxInterval)) {
      try {
        final visionImage = visionImageFromCameraImage(image);
        if (!_liveFrameStopwatch.isRunning) {
          _liveFrameStopwatch.start();
        }
        var ts = _liveFrameStopwatch.elapsedMilliseconds;
        if (ts <= _lastBoxTimestampMs) ts = _lastBoxTimestampMs + 1;
        _lastBoxTimestampMs = ts;
        _boxBusy = true;
        _lastBoxDispatchedAt = now;
        _pendingBoxMeta.add(
          _PendingBoxFrameMeta(
            rawWidth: image.width,
            rawHeight: image.height,
            rotationDegrees: rotation,
            mirror: mirrored,
            dispatchedAt: now,
          ),
        );
        while (_pendingBoxMeta.length > 8) {
          _pendingBoxMeta.removeAt(0);
        }
        liveDetector.detectAsync(
          visionImage,
          timestampMilliseconds: ts,
          rotationDegrees: rotation,
        );
      } catch (_) {
        if (_pendingBoxMeta.isNotEmpty) {
          _pendingBoxMeta.removeLast();
        }
        _boxBusy = false;
      }
    }

    // 2. Throttled MobileCLIP open-vocab / personal embedding (~650 ms).
    if (runObjectPipelines &&
        _openVocab != null &&
        !_clipBusy &&
        (_lastClipDispatchedAt == null ||
            now.difference(_lastClipDispatchedAt!) >= liveClipInterval)) {
      _clipBusy = true;
      _lastClipDispatchedAt = now;
      final gen = _generation;
      unawaited(
        _runLiveClip(
          image,
          rotation: rotation,
          mirror: mirrored,
          generation: gen,
        ),
      );
    }

    // 3. Throttled ML Kit OCR text scanner (~1300 ms in Everything, ~850 ms in Read book / text).
    final ocrInterval = _assistMode == VisionAssistMode.readBookText
        ? liveOcrBookInterval
        : liveOcrInterval;
    if (_ocrService != null &&
        _assistMode != VisionAssistMode.objectsOnly &&
        !_ocrBusy &&
        (_lastOcrDispatchedAt == null ||
            now.difference(_lastOcrDispatchedAt!) >= ocrInterval)) {
      _ocrBusy = true;
      _lastOcrDispatchedAt = now;
      final gen = _generation;
      unawaited(
        _runLiveOcr(
          image,
          rotation: rotation,
          mirror: mirrored,
          generation: gen,
        ),
      );
    }
    // 4. Throttled center-patch ambient light & HSV color readout (~900 ms).
    if (image.planes.length >= 3 &&
        (_lastLightColorAt == null ||
            now.difference(_lastLightColorAt!) >= liveLightColorInterval)) {
      _lastLightColorAt = now;
      try {
        final lightResult = PixelColorLightAnalyzer.analyzeYuvCenterPatch(
          image.planes[0].bytes,
          image.planes[1].bytes,
          image.planes[2].bytes,
          width: image.width,
          height: image.height,
          yRowStride: image.planes[0].bytesPerRow,
          uvRowStride: image.planes[1].bytesPerRow,
          uvPixelStride: image.planes[1].bytesPerPixel ?? 1,
        );
        final prev = latestLightAndColor;
        latestLightAndColor = lightResult;
        if (prev == null ||
            prev.lightCondition != lightResult.lightCondition ||
            prev.colorName != lightResult.colorName) {
          _rebuildCrosswalkAdvisory();
          notifyListeners();
        }
      } catch (_) {
        // Ignore transient YUV buffer layout errors on single frames.
      }
    }
  }

  Future<void> _runLiveClip(
    CameraImage image, {
    required int rotation,
    required bool mirror,
    required int generation,
  }) async {
    try {
      final emb = await _openVocab!.embedYuvFrame(
        image,
        rotationDegrees: rotation,
        mirror: mirror,
      );
      if (_disposed ||
          generation != _generation ||
          !_isLiveStreaming ||
          hasCaptured) {
        return;
      }
      if (emb != null && emb.isNotEmpty) {
        lastImageEmbedding = emb;
        liveOpenVocabMatches = _matchEmbedding(emb);
        _rebuildLiveMergedState();
        final announcedTarget = _evaluateFindTarget();
        if (!announcedTarget) {
          _maybeAutoSpeak();
        }
        notifyListeners();
      }
    } catch (_) {
      // Ignore transient YUV conversion/inference failures on single frames.
    } finally {
      _clipBusy = false;
    }
  }

  Future<void> _runLiveOcr(
    CameraImage image, {
    required int rotation,
    required bool mirror,
    required int generation,
  }) async {
    try {
      final ocr = await _ocrService!.recognizeYuvFrame(
        image,
        rotationDegrees: rotation,
        mirror: mirror,
      );
      if (_disposed ||
          generation != _generation ||
          !_isLiveStreaming ||
          hasCaptured ||
          _assistMode == VisionAssistMode.objectsOnly) {
        return;
      }
      if (ocr != null && ocr.hasReadableText) {
        _emptyOcrStreak = 0;
        _setOcrResult(ocr);
        _maybeAutoSpeak();
        notifyListeners();
      } else if (ocr != null && !ocr.hasReadableText && latestOcr != null) {
        _emptyOcrStreak++;
        if (_emptyOcrStreak >= 2) {
          _setOcrResult(null);
          notifyListeners();
        }
      }
    } catch (_) {
      // Ignore transient OCR failures on single frames.
    } finally {
      _ocrBusy = false;
    }
  }

  void _onLiveBoxResult(DetectionResult result, {required int generation}) {
    _boxBusy = false;
    if (_disposed ||
        generation != _generation ||
        !_isLiveStreaming ||
        hasCaptured) {
      _pendingBoxMeta.clear();
      return;
    }

    final meta =
        _pendingBoxMeta.isNotEmpty ? _pendingBoxMeta.removeAt(0) : null;
    final rotation = meta?.rotationDegrees ?? frameRotation;
    final mirrored = meta?.mirror ?? frameMirrored;
    final quarterTurns = ((rotation ~/ 90) % 4 + 4) % 4;
    final srcW = result.imageWidth > 0 ? result.imageWidth : (meta?.rawWidth ?? imageWidth);
    final srcH = result.imageHeight > 0 ? result.imageHeight : (meta?.rawHeight ?? imageHeight);
    final alreadyUpright = meta != null &&
        meta.rawWidth > 0 &&
        meta.rawHeight > 0 &&
        meta.rawWidth != meta.rawHeight &&
        result.imageWidth == (quarterTurns.isOdd ? meta.rawHeight : meta.rawWidth) &&
        result.imageHeight == (quarterTurns.isOdd ? meta.rawWidth : meta.rawHeight);
    final effectiveRotation = alreadyUpright ? 0 : rotation;
    final effTurns = ((effectiveRotation ~/ 90) % 4 + 4) % 4;
    final uprightW = effTurns.isOdd ? srcH : srcW;
    final uprightH = effTurns.isOdd ? srcW : srcH;

    if (uprightW > 0 && uprightH > 0) {
      imageWidth = uprightW;
      imageHeight = uprightH;
    }

    final transformed = <DetectedObject>[
      for (final obj in result.objects)
        () {
          final box = uprightDetectionBox(
            box: BioSenseBox(
              left: obj.left.toDouble(),
              top: obj.top.toDouble(),
              right: obj.right.toDouble(),
              bottom: obj.bottom.toDouble(),
            ),
            frameWidth: srcW,
            frameHeight: srcH,
            rotationDegrees: effectiveRotation,
            mirror: mirrored,
          );
          return DetectedObject(
            label: obj.label,
            score: obj.score,
            left: box.left.round(),
            top: box.top.round(),
            right: box.right.round(),
            bottom: box.bottom.round(),
          );
        }(),
    ];

    liveBoxDetections = List<DetectedObject>.unmodifiable(transformed);
    _rebuildLiveMergedState();
    final announcedTarget = _evaluateFindTarget();
    if (!announcedTarget) {
      _maybeAutoSpeak();
    }
    notifyListeners();
  }

  void _rebuildLiveMergedState() {
    _boxedDetections = liveBoxDetections;
    openVocabMatches = liveOpenVocabMatches;
    detections = _mergeDetections(
      boxed: liveBoxDetections,
      openVocab: liveOpenVocabMatches,
      width: imageWidth,
      height: imageHeight,
    );
    _rebuildCrosswalkAdvisory();
  }

  void _setOcrResult(TextOcrResult? ocr) {
    latestOcr = ocr;
    latestOcrHighlights = (ocr != null && ocr.hasReadableText)
        ? OcrHighlightsExtractor.extract(ocr.text)
        : null;
  }

  void _rebuildCrosswalkAdvisory() {
    final labels = <String>[
      for (final match in openVocabMatches) match.label,
      for (final box in _boxedDetections) box.label,
    ];
    if (labels.isEmpty) {
      latestCrosswalk = null;
      return;
    }
    final light = latestLightAndColor;
    final rgbHint = light == null
        ? null
        : <int>[light.averageRed, light.averageGreen, light.averageBlue];
    latestCrosswalk = TrafficSignalAdvisory.analyze(labels, rgbHint: rgbHint);
  }

  bool _evaluateFindTarget() {
    final target = findTargetLabel?.trim();
    if (target == null || target.isEmpty) {
      findTargetSpottedNow = false;
      findTargetDirectionCue = null;
      return false;
    }

    final targetLower = target.toLowerCase();
    bool matchesLabel(String candidate) {
      final norm = _normalizeLabel(candidate);
      if (norm.isEmpty) return false;
      return norm.contains(targetLower) ||
          (norm.length >= 3 && targetLower.contains(norm));
    }

    String? direction;
    DetectedObject? bestBox;
    for (final box in _boxedDetections) {
      if (matchesLabel(box.label) &&
          (bestBox == null || box.score > bestBox.score)) {
        bestBox = box;
      }
    }
    if (bestBox != null) {
      direction = switch (bestBox.horizontalPosition(imageWidth)) {
        'left side of the image' => 'on the left',
        'right side of the image' => 'on the right',
        'middle of the image' => 'in the center',
        _ => 'in front of camera',
      };
    } else {
      final hasMatch = openVocabMatches.any((m) => matchesLabel(m.label)) ||
          detections.any((d) => matchesLabel(d.label));
      if (hasMatch) {
        direction = 'in front of camera';
      }
    }

    if (direction == null) {
      findTargetSpottedNow = false;
      findTargetDirectionCue = null;
      return false;
    }

    findTargetSpottedNow = true;
    final cue = '$target spotted $direction';
    findTargetDirectionCue = cue;

    final now = _clock();
    final key = '$targetLower:$direction';
    final shouldAlert = _lastFindAlertKey != key ||
        _lastFindAlertAt == null ||
        now.difference(_lastFindAlertAt!) >= findTargetAlertCooldown;
    if (!shouldAlert) return false;

    _lastFindAlertKey = key;
    _lastFindAlertAt = now;
    final alertService = _alertService;
    if (alertService != null) {
      unawaited(alertService.vibrate('medium').catchError((_) {}));
      unawaited(alertService.playTone('medium').catchError((_) {}));
    }
    unawaited(
      AppVoice.announce(
        cue,
        announceKey: 'find_target:$key',
        cooldown: findTargetAlertCooldown,
      ),
    );
    return true;
  }

  List<OpenVocabMatch> _matchEmbedding(List<double> embedding) {
    final index = _vocabIndex ?? OpenVocabIndex.empty(embeddingDim: embedding.length);
    return index.match(
      embedding,
      personalItems: _personalObjects,
    );
  }

  static String _normalizeLabel(String raw) => raw.trim().toLowerCase();

  List<DetectedObject> _mergeDetections({
    required List<DetectedObject> boxed,
    required List<OpenVocabMatch> openVocab,
    required int width,
    required int height,
  }) {
    if (openVocab.isEmpty) {
      return List<DetectedObject>.unmodifiable(boxed);
    }

    final w = width > 0 ? width : 640;
    final h = height > 0 ? height : 480;
    final left = w ~/ 4;
    final top = h ~/ 4;
    final right = (w * 3) ~/ 4;
    final bottom = (h * 3) ~/ 4;

    final boxedLabels = <String>{
      for (final obj in boxed) _normalizeLabel(obj.label),
    };

    final merged = <DetectedObject>[];
    // Prioritize open-vocabulary (and personal taught) matches so the most
    // likely object is spoken first, instead of a wrong COCO box (e.g. keys
    // misread as scissors).
    for (final match in openVocab) {
      if (match.isPersonal) {
        merged.add(
          DetectedObject(
            label: match.label,
            score: match.confidence,
            left: left,
            top: top,
            right: right,
            bottom: bottom,
          ),
        );
      }
    }
    for (final match in openVocab) {
      if (match.isPersonal) continue;
      if (boxedLabels.contains(_normalizeLabel(match.label))) continue;
      merged.add(
        DetectedObject(
          label: match.label,
          score: match.confidence,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
        ),
      );
    }
    merged.addAll(boxed);
    return List<DetectedObject>.unmodifiable(merged);
  }

  void _maybeAutoSpeak() {
    if (_disposed || !_autoSpeakEnabled || !_isLiveStreaming || hasCaptured) {
      return;
    }
    final textActive = hasReadableText && _assistMode != VisionAssistMode.objectsOnly;
    final objectsActive =
        detections.isNotEmpty && _assistMode != VisionAssistMode.readBookText;
    final crosswalkActive = latestCrosswalk?.hasSignal ?? false;
    if (!textActive && !objectsActive && !crosswalkActive) return;

    final objSig = objectsActive
        ? detections.take(3).map((d) => _normalizeLabel(d.label)).join('|')
        : '';
    final textSig = textActive ? 'ocr:${latestOcr!.cleanSpeechText}' : '';
    final crosswalkSig =
        crosswalkActive ? 'cw:${latestCrosswalk!.state.name}' : '';
    final signature = [
      if (objSig.isNotEmpty) objSig,
      if (textSig.isNotEmpty) textSig,
      if (crosswalkSig.isNotEmpty) crosswalkSig,
    ].join('|');
    if (signature.isEmpty || signature == _lastSpokenSignature) return;

    final now = _clock();
    final lastAt = _lastSpokenAt;
    if (lastAt != null && now.difference(lastAt) < autoSpeakCooldown) {
      return;
    }

    _lastSpokenSignature = signature;
    _lastSpokenAt = now;
    unawaited(
      AppVoice.announce(
        _autoSpeakMessage(textActive: textActive),
        announceKey: signature,
        cooldown: autoSpeakCooldown,
      ),
    );
  }

  String _autoSpeakMessage({required bool textActive}) {
    final highlights = latestOcrHighlights;
    final prefix = (textActive && highlights != null && highlights.hasHighlights)
        ? '${highlights.spokenHighlightsSummary} '
        : '';
    final crosswalk = latestCrosswalk;
    final suffix = (crosswalk != null && crosswalk.hasSignal)
        ? ' ${crosswalk.label}. ${crosswalk.advisoryDisclaimer}'
        : '';
    return '$prefix${sceneSummary()}$suffix';
  }

  bool _isBoxedDetection(DetectedObject object) {
    for (final boxed in _boxedDetections) {
      if (identical(boxed, object)) return true;
    }
    return false;
  }

  OpenVocabMatch? _matchForDetection(DetectedObject object) {
    final norm = _normalizeLabel(object.label);
    for (final match in openVocabMatches) {
      if (_normalizeLabel(match.label) == norm) return match;
    }
    return null;
  }

  /// Deterministic natural-language 2D summary generated strictly from detected
  /// labels, horizontal image positions (never distance, depth, or collision
  /// claims), and optional offline OCR text.
  String sceneSummary() {
    final textActive = hasReadableText && _assistMode != VisionAssistMode.objectsOnly;
    if (_assistMode == VisionAssistMode.readBookText && textActive) {
      return 'Reading text: ${latestOcr!.cleanSpeechText}';
    }
    if (detections.isEmpty) {
      if (textActive) {
        return 'Reading text: ${latestOcr!.cleanSpeechText}';
      }
      return 'No objects detected yet. Point the camera around or ask me to find a specific item.';
    }
    final phrases = <String>[
      for (final object in detections.take(12))
        if (_isBoxedDetection(object))
          '${_indefiniteArticle(object.label)} ${_positionPhrase(object.horizontalPosition(imageWidth))}'
        else if (_matchForDetection(object)?.isPersonal ?? false)
          '${object.label} (personal item)'
        else
          '${object.label} in view',
    ];
    final joined = switch (phrases.length) {
      1 => phrases.first,
      2 => '${phrases[0]} and ${phrases[1]}',
      _ => '${phrases.sublist(0, phrases.length - 1).join(', ')}, and ${phrases.last}',
    };
    final countPrefix = detections.length > 1 ? 'I can see ${detections.length} things. ' : '';
    final objectsSummary = detections.length > 12
        ? '${countPrefix}Detected $joined, plus ${detections.length - 12} more.'
        : '${countPrefix}Detected $joined.';
    if (textActive) {
      return '$objectsSummary Visible text: ${latestOcr!.cleanSpeechText}';
    }
    return objectsSummary;
  }

  static String _indefiniteArticle(String rawLabel) {
    final label = rawLabel.trim();
    if (label.isEmpty) return 'an object';
    final first = label[0].toLowerCase();
    final article =
        (first == 'a' || first == 'e' || first == 'i' || first == 'o' || first == 'u')
            ? 'an'
            : 'a';
    return '$article $label';
  }

  static String _positionPhrase(String horizontalPosition) =>
      switch (horizontalPosition) {
        'left side of the image' => 'on the left side of the image',
        'right side of the image' => 'on the right side of the image',
        'middle of the image' => 'in the middle of the image',
        _ => 'at an unknown position in the image',
      };

  String voiceDescription() {
    final textActive = hasReadableText && _assistMode != VisionAssistMode.objectsOnly;
    final highlights = latestOcrHighlights;
    final highlightsPrefix =
        (textActive && highlights != null && highlights.hasHighlights)
            ? '${highlights.spokenHighlightsSummary} '
            : '';
    final lightSuffix =
        latestLightAndColor != null ? ' ${lightAndColorSummary()}' : '';
    final crosswalk = latestCrosswalk;
    final crosswalkSuffix = (crosswalk != null && crosswalk.hasSignal)
        ? ' ${crosswalk.label}. ${crosswalk.advisoryDisclaimer}'
        : '';

    if (_assistMode == VisionAssistMode.readBookText && textActive) {
      return '${highlightsPrefix}Reading text: ${latestOcr!.cleanSpeechText}'
          '$lightSuffix$crosswalkSuffix';
    }
    if (detections.isEmpty) {
      if (textActive) {
        return '${highlightsPrefix}Reading text: ${latestOcr!.cleanSpeechText}'
            '$lightSuffix$crosswalkSuffix';
      }
      if (lightSuffix.isEmpty && crosswalkSuffix.isEmpty) {
        return 'No objects were detected.';
      }
      return 'No objects were detected.$lightSuffix$crosswalkSuffix';
    }
    final names = <String>[
      for (final object in detections.take(12))
        if (_isBoxedDetection(object))
          '${object.label}, ${(object.score * 100).toStringAsFixed(0)} percent, '
              '${object.horizontalPosition(imageWidth)}'
        else
          '${object.label}, ${(object.score * 100).toStringAsFixed(0)} percent, in view',
    ];
    final countPrefix = detections.length > 1 ? 'I can see ${detections.length} things. ' : '';
    final base =
        '${countPrefix}Detected: ${names.join('; ')}. Positions are approximate image positions, '
        'not distances.';
    final textPart =
        textActive ? ' Visible text: ${latestOcr!.cleanSpeechText}' : '';
    return '$highlightsPrefix$base$textPart$lightSuffix$crosswalkSuffix';
  }

  Future<T> _withTimeout<T>(Future<T> future, int generation) {
    _cancelActiveTimer();
    final completer = Completer<T>();
    final timer = Timer(_operationTimeout, () {
      if (_activeTimer != null) _activeTimer = null;
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Operation timed out.', _operationTimeout),
        );
      }
    });
    _activeTimer = timer;
    future.then(
      (value) {
        timer.cancel();
        if (_activeTimer == timer) _activeTimer = null;
        if (!completer.isCompleted && !_disposed && generation == _generation) {
          completer.complete(value);
        } else if (!completer.isCompleted) {
          completer.completeError(StateError('Operation cancelled'));
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        timer.cancel();
        if (_activeTimer == timer) _activeTimer = null;
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    return completer.future;
  }

  void _cancelActiveTimer() {
    _activeTimer?.cancel();
    _activeTimer = null;
  }

  void _setError(Object error, MindPictureAction action) {
    status = MindPictureStatus.error;
    lastFailedAction = action;
    if (error is TimeoutException) {
      errorCode = 'timeout';
      errorMessage = 'Operation timed out. Please try again.';
    } else if (_isPermissionError(error)) {
      errorCode = 'permission';
      errorMessage =
          'Camera permission was denied. Allow camera access in system settings to use MindPicture.';
    } else {
      errorCode = 'general';
      errorMessage =
          (action == MindPictureAction.capture || action == MindPictureAction.analyzeFile)
              ? 'Could not analyse the image: $error'
              : '$error';
    }
  }

  bool _isPermissionError(Object error) {
    if (error is CameraPermissionException) return true;
    return '$error'.toLowerCase().contains('permission');
  }

  void _deleteTempFile(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {
      // Best-effort cleanup of temporary capture files.
    }
  }

  Future<void> _safeDisposeResources() async {
    final liveSub = _liveResultsSub;
    _liveResultsSub = null;
    await Future.wait([
      () async {
        try {
          await liveSub?.cancel();
        } catch (_) {}
      }(),
      () async {
        try {
          await _detector.dispose();
        } catch (_) {
          // Ignore partial-init disposal errors.
        }
      }(),
      () async {
        try {
          await _capture.dispose();
        } catch (_) {
          // Ignore partial-init disposal errors.
        }
      }(),
      () async {
        try {
          await _liveDetector?.dispose();
        } catch (_) {}
      }(),
      () async {
        try {
          await _openVocab?.dispose();
        } catch (_) {}
      }(),
      () async {
        try {
          await _ocrService?.dispose();
        } catch (_) {}
      }(),
      if (_alertServiceInjected)
        () async {
          try {
            await _alertService?.dispose();
          } catch (_) {}
        }(),
    ]);
  }

  @visibleForTesting
  void handleLifecycleChange(AppLifecycleState state) => _onLifecycle(state);

  void _onLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.inactive) {
      unawaited(AppVoice.stop());
      return;
    }
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      if (!_isInitialized &&
          !_detectorInitialized &&
          status != MindPictureStatus.initializing &&
          status != MindPictureStatus.analyzing) {
        return;
      }
      _generation++;
      _cancelActiveTimer();
      _isInitialized = false;
      _detectorInitialized = false;
      _isLiveStreaming = false;
      _liveDetectorAvailable = false;
      _boxBusy = false;
      _clipBusy = false;
      _ocrBusy = false;
      _pendingBoxMeta.clear();
      errorMessage = null;
      errorCode = null;
      lastFailedAction = null;
      status = MindPictureStatus.idle;
      unawaited(AppVoice.stop());
      unawaited(_safeDisposeResources());
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _cancelActiveTimer();
    _isInitialized = false;
    _detectorInitialized = false;
    _isLiveStreaming = false;
    _liveDetectorAvailable = false;
    _boxBusy = false;
    _clipBusy = false;
    _ocrBusy = false;
    _pendingBoxMeta.clear();
    _lifecycleListener?.dispose();
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    imagePath = null;
    unawaited(_safeDisposeResources());
    super.dispose();
  }
}
