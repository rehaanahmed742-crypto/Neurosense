import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../../sharedcontext/data/speech_service.dart';
import '../data/camera_frame_conversion.dart';
import '../data/isl_inference_service.dart';
import '../data/isl_prototype_service.dart';
import '../domain/frame_scheduler.dart';
import '../domain/landmark_features.dart';
import '../domain/multi_hand_landmarks.dart';
import '../domain/temporal_landmark_buffer.dart';
import '../domain/temporal_sign_stabilizer.dart';
import 'preview_transform.dart';

enum GestureMindStatus { idle, starting, running, stopping, error, unsupported }

enum GestureRecognitionMode { genericGestures, isl, asl }

enum IslTaskMode { alphabetDigits, isolatedWords, prototype10k }

enum AslTaskMode { dailyWords, prototypeIndex }

/// Single turn in the live face-to-face Deaf <-> Hearing conversation bridge.
@immutable
class BridgeTurn {
  const BridgeTurn({
    required this.role,
    required this.text,
    required this.timestamp,
    required this.languageTag,
  });

  /// `'signer'` or `'speaker'`.
  final String role;
  final String text;
  final DateTime timestamp;
  final String languageTag;

  bool get isSigner => role == 'signer';
  bool get isSpeaker => role == 'speaker';
}

/// Narrow camera session boundary so [GestureMindController] can be unit-tested
/// without platform camera channels.
abstract class GestureCameraSession {
  CameraController? get controller;
  CameraDescription get description;
  DeviceOrientation get deviceOrientation;
  bool get isStreamingImages;
  Future<void> initialize();
  Future<void> startImageStream(void Function(CameraImage image) onAvailable);
  Future<void> stopImageStream();
  Future<void> dispose();
}

class _RealCameraSession implements GestureCameraSession {
  _RealCameraSession(this._controller);

  final CameraController _controller;

  @override
  CameraController? get controller => _controller;

  @override
  CameraDescription get description => _controller.description;

  @override
  DeviceOrientation get deviceOrientation => _controller.value.deviceOrientation;

  @override
  bool get isStreamingImages => _controller.value.isStreamingImages;

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) =>
      _controller.startImageStream(onAvailable);

  @override
  Future<void> stopImageStream() => _controller.stopImageStream();

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Narrow hand-landmarker session boundary so [GestureMindController] can be
/// unit-tested without native MediaPipe runtimes.
abstract class HandLandmarkerSession {
  Stream<HandLandmarkerResult> get results;
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  });
  Future<void> dispose();
}

class _RealHandLandmarkerSession implements HandLandmarkerSession {
  _RealHandLandmarkerSession(this._landmarker);

  final HandLandmarker _landmarker;

  @override
  Stream<HandLandmarkerResult> get results => _landmarker.results;

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) =>
      _landmarker.detectAsync(
        image,
        timestampMilliseconds: timestampMilliseconds,
        rotationDegrees: rotationDegrees,
      );

  @override
  Future<void> dispose() => _landmarker.dispose();
}

/// Immutable snapshot driving targeted landmark & status overlays without
/// rebuilding the camera preview or prediction cards.
@immutable
class GestureOverlayState {
  const GestureOverlayState({
    this.hands = const [],
    this.frameSize,
    this.frameRotation = 0,
    this.frameMirrored = false,
    this.handCount = 0,
    this.temporalBufferedFrames = 0,
    this.fitMode = PreviewFitMode.contain,
    this.showFramingGuide = false,
  });

  final List<List<NormalizedLandmark>> hands;
  final Size? frameSize;
  final int frameRotation;
  final bool frameMirrored;
  final int handCount;
  final int temporalBufferedFrames;
  final PreviewFitMode fitMode;
  final bool showFramingGuide;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is GestureOverlayState &&
            listEquals(other.hands, hands) &&
            other.frameSize == frameSize &&
            other.frameRotation == frameRotation &&
            other.frameMirrored == frameMirrored &&
            other.handCount == handCount &&
            other.temporalBufferedFrames == temporalBufferedFrames &&
            other.fitMode == fitMode &&
            other.showFramingGuide == showFramingGuide);
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(hands),
        frameSize,
        frameRotation,
        frameMirrored,
        handCount,
        temporalBufferedFrames,
        fitMode,
        showFramingGuide,
      );
}

/// Immutable snapshot driving targeted recognition-result UI updates.
@immutable
class GesturePredictionState {
  const GesturePredictionState({
    this.prediction,
    this.islStabilizedLabel,
    this.pendingCandidate,
    this.topSignMatches = const [],
    this.activeSignModelAvailable = false,
    this.islModelAvailability = IslModelAvailability.unknown,
    this.islModelVersion,
    this.confidenceThreshold = 0.6,
  });

  final GesturePrediction? prediction;
  final String? islStabilizedLabel;
  final String? pendingCandidate;
  final List<IslPrototypeMatch> topSignMatches;
  final bool activeSignModelAvailable;
  final IslModelAvailability islModelAvailability;
  final String? islModelVersion;
  final double confidenceThreshold;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is GesturePredictionState &&
            identical(other.prediction, prediction) &&
            other.islStabilizedLabel == islStabilizedLabel &&
            other.pendingCandidate == pendingCandidate &&
            listEquals(other.topSignMatches, topSignMatches) &&
            other.activeSignModelAvailable == activeSignModelAvailable &&
            other.islModelAvailability == islModelAvailability &&
            other.islModelVersion == islModelVersion &&
            other.confidenceThreshold == confidenceThreshold);
  }

  @override
  int get hashCode => Object.hash(
        prediction,
        islStabilizedLabel,
        pendingCandidate,
        Object.hashAll(topSignMatches),
        activeSignModelAvailable,
        islModelAvailability,
        islModelVersion,
        confidenceThreshold,
      );
}

class _FrameMetadata {
  const _FrameMetadata({
    required this.size,
    required this.rotation,
    required this.mirrored,
  });

  final Size size;
  final int rotation;
  final bool mirrored;
}

/// Owns the camera pipeline and runs gesture or bimanual ISL inference off-screen
/// using a bounded latest-frame adaptive scheduler (`maxInFlight = 1`).
class GestureMindController extends ChangeNotifier {
  GestureMindController({
    MlpEngine? engine,
    Future<MlpEngine> Function()? engineLoader,
    Future<List<CameraDescription>> Function()? cameraEnumerator,
    Future<bool> Function()? cameraPermission,
    GestureCameraSession Function(CameraDescription description)? cameraFactory,
    Future<HandLandmarkerSession> Function()? landmarkerFactory,
    DateTime Function()? clock,
    this.confidenceThreshold = 0.6,
    IslInferenceService? islService,
    IslInferenceService? islTemporalService,
    IslInferenceService? aslService,
    IslPrototypeService? islProtoService,
    IslPrototypeService? aslProtoService,
    SpeechRecognizer? speechRecognizer,
    Future<bool> Function()? microphonePermission,
    TemporalLandmarkBuffer? temporalBuffer,
    TemporalSignStabilizer? signStabilizer,
    BimanualFeatureExtractor? bimanualExtractor,
    GestureRecognitionMode initialMode = GestureRecognitionMode.genericGestures,
    IslTaskMode initialIslTaskMode = IslTaskMode.alphabetDigits,
    AslTaskMode initialAslTaskMode = AslTaskMode.dailyWords,
  })  : _engine = engine,
        _engineLoader = engineLoader,
        _enumerateCameras = cameraEnumerator ?? availableCameras,
        _cameraPermission = cameraPermission ?? _defaultCameraPermission,
        _microphonePermission =
            microphonePermission ?? _defaultMicrophonePermission,
        _cameraFactory = cameraFactory ?? _defaultCameraFactory,
        _landmarkerFactory = landmarkerFactory ?? _defaultLandmarkerFactory,
        _now = clock ?? DateTime.now,
        _islService = islService ?? IslInferenceService(),
        _islTemporalService = islTemporalService ??
            IslInferenceService(assetPath: IslInferenceService.defaultTemporalAssetPath),
        _aslService = aslService ??
            IslInferenceService(assetPath: IslInferenceService.defaultAslAssetPath),
        _islProtoService = islProtoService ??
            IslPrototypeService(
              assetPath: IslPrototypeService.defaultIslProtoAssetPath,
            ),
        _aslProtoService = aslProtoService ??
            IslPrototypeService(
              assetPath: IslPrototypeService.defaultAslProtoAssetPath,
            ),
        _speechRecognizer = speechRecognizer ?? PluginSpeechRecognizer(),
        _temporalBuffer = temporalBuffer ?? TemporalLandmarkBuffer(),
        _signStabilizer = signStabilizer ?? TemporalSignStabilizer(),
        _bimanualExtractor =
            bimanualExtractor ?? const BimanualFeatureExtractor(),
        _mode = initialMode,
        _islTaskMode = initialIslTaskMode,
        _aslTaskMode = initialAslTaskMode {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    _speechResultSub = _speechRecognizer.results.listen(_onHearingSpeechResult);
    _speechErrorSub = _speechRecognizer.errors.listen(_onHearingSpeechError);
    _speechStatusSub = _speechRecognizer.statuses.listen(_onHearingSpeechStatus);
  }

  static const Set<String> negativeLabels = {'no_gesture'};
  static const int _maxFrameMetadataEntries = 32;
  static const int _maxCompositionHistory = 40;
  static const int _maxBridgeTurns = 30;
  static const Duration _feedbackCooldown = Duration(milliseconds: 1500);

  late final AppLifecycleListener _lifecycleListener;

  final MlpEngine? _engine;
  final Future<MlpEngine> Function()? _engineLoader;
  final Future<List<CameraDescription>> Function() _enumerateCameras;
  final Future<bool> Function() _cameraPermission;
  final Future<bool> Function() _microphonePermission;
  final GestureCameraSession Function(CameraDescription description) _cameraFactory;
  final Future<HandLandmarkerSession> Function() _landmarkerFactory;
  final DateTime Function() _now;
  final IslInferenceService _islService;
  final IslInferenceService _islTemporalService;
  final IslInferenceService _aslService;
  final IslPrototypeService _islProtoService;
  final IslPrototypeService _aslProtoService;
  final SpeechRecognizer _speechRecognizer;
  final TemporalLandmarkBuffer _temporalBuffer;
  final TemporalSignStabilizer _signStabilizer;
  final BimanualFeatureExtractor _bimanualExtractor;

  late final StreamSubscription<SpeechEvent> _speechResultSub;
  late final StreamSubscription<String> _speechErrorSub;
  late final StreamSubscription<String> _speechStatusSub;

  GestureRecognitionMode _mode;
  GestureRecognitionMode get mode => _mode;
  IslTaskMode _islTaskMode;
  IslTaskMode get islTaskMode => _islTaskMode;
  AslTaskMode _aslTaskMode;
  AslTaskMode get aslTaskMode => _aslTaskMode;
  bool get _isSignLanguageMode =>
      _mode == GestureRecognitionMode.isl ||
      _mode == GestureRecognitionMode.asl;
  bool get _isPrototypeModeActive =>
      (_mode == GestureRecognitionMode.isl &&
          _islTaskMode == IslTaskMode.prototype10k) ||
      (_mode == GestureRecognitionMode.asl &&
          _aslTaskMode == AslTaskMode.prototypeIndex);
  IslPrototypeService? get _activeProtoService {
    if (_mode == GestureRecognitionMode.isl) return _islProtoService;
    if (_mode == GestureRecognitionMode.asl) return _aslProtoService;
    return null;
  }

  IslInferenceService get _activeSignService {
    if (_mode == GestureRecognitionMode.asl) return _aslService;
    return _islTaskMode == IslTaskMode.alphabetDigits
        ? _islService
        : _islTemporalService;
  }

  double confidenceThreshold;
  GestureMindStatus status = GestureMindStatus.idle;
  String? errorMessage;
  String? errorCode;

  /// Incremented for start/stop/switchCamera/dispose lifecycle cancellation.
  int _lifecycleGeneration = 0;

  /// Incremented whenever a capture session or mode changes so stale async
  /// inference or asset-loading callbacks cannot overwrite newer state.
  int _generation = 0;

  /// Incremented when hand state clears (empty/two-hand/invalid), mode switches,
  /// or a new frame is dispatched so stale async classifications cannot overwrite
  /// cleared state.
  int _inferenceGeneration = 0;

  bool _disposed = false;
  Future<void>? _islLoadInFlight;
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastMetricsUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  final LatestFrameScheduler _scheduler = LatestFrameScheduler();
  Uint8List? _reusableRgbBuffer;
  PreviewFitMode _previewFitMode = PreviewFitMode.contain;
  bool _showFramingGuide = false;
  bool _autoSpeakGeneric = true;

  PreviewFitMode get previewFitMode => _previewFitMode;
  bool get showFramingGuide => _showFramingGuide;
  bool get autoSpeakGeneric => _autoSpeakGeneric;
  GestureMindPerformanceSnapshot get performanceSnapshot => _scheduler.snapshot();

  final ValueNotifier<GestureOverlayState> overlayListenable =
      ValueNotifier<GestureOverlayState>(const GestureOverlayState());
  final ValueNotifier<GesturePredictionState> predictionListenable =
      ValueNotifier<GesturePredictionState>(const GesturePredictionState());
  final ValueNotifier<GestureMindPerformanceSnapshot> performanceListenable =
      ValueNotifier<GestureMindPerformanceSnapshot>(
    const GestureMindPerformanceSnapshot(),
  );

  GestureCameraSession? _camera;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool get canSwitchCamera => _cameras.length > 1;
  HandLandmarkerSession? _landmarker;
  StreamSubscription<HandLandmarkerResult>? _results;
  Stopwatch _clock = Stopwatch();
  int _lastTimestamp = -1;
  int _lastIslTimestamp = -1;
  bool _cameraStarted = false;

  final Map<int, _FrameMetadata> _frameMetadata = <int, _FrameMetadata>{};
  List<double>? _lastFeatures;
  String? _lastFeedbackLabel;
  DateTime? _lastFeedbackAt;

  int handCount = 0;
  int rejectedTwoHands = 0;
  int rejectedFrames = 0;
  GesturePrediction? prediction;
  List<NormalizedLandmark>? overlayLandmarks;
  List<List<NormalizedLandmark>> overlayHands = const [];

  /// Stabilized ISL sign label currently meeting sliding-window consensus.
  String? islStabilizedLabel;

  /// Candidate ISL sign ready for explicit user confirmation into composed text.
  String? pendingCandidate;

  /// Top-3 retrieved prototype matches when a prototype encoder mode is active.
  List<IslPrototypeMatch> topSignMatches = const [];

  final List<BridgeTurn> _bridgeTurns = <BridgeTurn>[];
  bool isHearingMicListening = false;
  String hearingLiveTranscript = '';
  String? hearingMicError;
  bool _committedCurrentTranscript = false;

  final List<String> _composedTokens = <String>[];
  final List<List<String>> _compositionHistory = <List<String>>[];

  /// The delivered frame's size in pixels, before any rotation/uprighting.
  Size? frameSize;

  /// Clockwise rotation, in degrees, that stands the delivered frame upright.
  int frameRotation = 0;

  /// Whether x is reflected for the front-facing preview.
  bool frameMirrored = false;

  CameraController? get camera => _camera?.controller;
  bool get isRunning => status == GestureMindStatus.running;

  bool get activeSignModelAvailable => _isPrototypeModeActive
      ? (_activeProtoService?.isAvailable ?? false)
      : _activeSignService.isAvailable;
  bool get islModelAvailable => activeSignModelAvailable;
  IslModelAvailability get islModelAvailability => _isPrototypeModeActive
      ? (_activeProtoService?.availability ?? IslModelAvailability.unavailable)
      : _activeSignService.availability;
  String? get islModelError => _isPrototypeModeActive
      ? _activeProtoService?.errorMessage
      : _activeSignService.errorMessage;
  String? get islModelVersion => _isPrototypeModeActive
      ? _activeProtoService?.modelVersion
      : _activeSignService.modelVersion;
  int get temporalBufferedFrames => _temporalBuffer.length;
  bool get temporalWindowValid => _temporalBuffer.hasValidWindow;

  List<BridgeTurn> get bridgeTurns => List<BridgeTurn>.unmodifiable(_bridgeTurns);
  List<String> get composedTokens => List<String>.unmodifiable(_composedTokens);
  bool get canUndoComposition => _compositionHistory.isNotEmpty;

  String get composedText {
    if (_composedTokens.isEmpty) return '';
    final buffer = StringBuffer();
    String? prevNonSpace;
    for (final token in _composedTokens) {
      if (token == ' ') {
        if (buffer.isNotEmpty && !buffer.toString().endsWith(' ')) {
          buffer.write(' ');
        }
        prevNonSpace = null;
        continue;
      }
      final needsSpace = buffer.isNotEmpty &&
          !buffer.toString().endsWith(' ') &&
          (token.length > 1 || (prevNonSpace != null && prevNonSpace.length > 1));
      if (needsSpace) {
        buffer.write(' ');
      }
      buffer.write(token);
      prevNonSpace = token;
    }
    return buffer.toString();
  }

  static const _thresholds = [0.5, 0.6, 0.7, 0.8];

  static Future<bool> _defaultCameraPermission() async =>
      (await Permission.camera.request()).isGranted;

  static Future<bool> _defaultMicrophonePermission() async =>
      (await Permission.microphone.request()).isGranted;

  static GestureCameraSession _defaultCameraFactory(CameraDescription description) {
    return _RealCameraSession(
      CameraController(
        description,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      ),
    );
  }

  static Future<HandLandmarkerSession> _defaultLandmarkerFactory() async {
    final bytes = await rootBundle.load('assets/mediapipe/hand_landmarker.task');
    final landmarker = await HandLandmarker.create(
      HandLandmarkerOptions(
        modelBytes: bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        numHands: 2, // Generic mode rejects two-hand frames; ISL mode uses both.
        runningMode: RunningMode.liveStream,
        delegate: Delegate.cpu,
      ),
    );
    return _RealHandLandmarkerSession(landmarker);
  }

  void _safeNotifyListeners() {
    if (_disposed) return;
    _publishOverlayAndPrediction(forceMetrics: true);
    notifyListeners();
  }

  void _publishOverlayAndPrediction({bool forceMetrics = false}) {
    if (_disposed) return;
    overlayListenable.value = GestureOverlayState(
      hands: overlayHands,
      frameSize: frameSize,
      frameRotation: frameRotation,
      frameMirrored: frameMirrored,
      handCount: handCount,
      temporalBufferedFrames: _temporalBuffer.length,
      fitMode: _previewFitMode,
      showFramingGuide: _showFramingGuide,
    );
    predictionListenable.value = GesturePredictionState(
      prediction: prediction,
      islStabilizedLabel: islStabilizedLabel,
      pendingCandidate: pendingCandidate,
      topSignMatches: topSignMatches,
      activeSignModelAvailable: activeSignModelAvailable,
      islModelAvailability: islModelAvailability,
      islModelVersion: islModelVersion,
      confidenceThreshold: confidenceThreshold,
    );
    final now = _now();
    if (forceMetrics ||
        now.difference(_lastMetricsUpdate) >= const Duration(milliseconds: 500)) {
      _lastMetricsUpdate = now;
      performanceListenable.value = _scheduler.snapshot();
    }
  }

  void setPreviewFitMode(PreviewFitMode nextMode) {
    if (_disposed || _previewFitMode == nextMode) return;
    _previewFitMode = nextMode;
    _publishOverlayAndPrediction();
    notifyListeners();
  }

  void togglePreviewFitMode() {
    setPreviewFitMode(
      _previewFitMode == PreviewFitMode.contain
          ? PreviewFitMode.cover
          : PreviewFitMode.contain,
    );
  }

  void toggleFramingGuide([bool? value]) {
    if (_disposed) return;
    final next = value ?? !_showFramingGuide;
    if (_showFramingGuide == next) return;
    _showFramingGuide = next;
    _publishOverlayAndPrediction();
    notifyListeners();
  }

  void setAutoSpeakGeneric(bool value) {
    if (_disposed || _autoSpeakGeneric == value) return;
    _autoSpeakGeneric = value;
    if (!value) {
      unawaited(AppVoice.stop());
    }
    notifyListeners();
  }

  /// Replaces composed text with an explicitly user-edited string.
  void setComposedText(String rawText) {
    if (_disposed) return;
    final trimmed = rawText.trim();
    _pushCompositionSnapshot();
    _composedTokens.clear();
    if (trimmed.isNotEmpty) {
      for (final token in trimmed.split(RegExp(r'\s+'))) {
        if (token.isNotEmpty) {
          _composedTokens.add(token);
        }
      }
    }
    _safeNotifyListeners();
  }

  /// Formats a raw sign label (e.g. `thank_you`) cleanly for display/speech.
  static String formatSignLabel(String rawLabel) =>
      rawLabel.trim().replaceAll('_', ' ');

  /// Switches between [GestureRecognitionMode.genericGestures],
  /// [GestureRecognitionMode.isl], and [GestureRecognitionMode.asl] without
  /// leaking camera resources.
  Future<void> setMode(GestureRecognitionMode nextMode) async {
    if (_disposed || _mode == nextMode) return;
    _mode = nextMode;
    final modeGen = ++_generation;
    _inferenceGeneration++;
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _lastFeedbackAt = null;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    pendingCandidate = null;
    topSignMatches = const [];
    _safeNotifyListeners();

    if (_isSignLanguageMode) {
      await _ensureIslLoaded(modeGen);
    }
  }

  Future<void> setIslTaskMode(IslTaskMode nextTaskMode) async {
    if (_disposed || _islTaskMode == nextTaskMode) return;
    _islTaskMode = nextTaskMode;
    final modeGen = ++_generation;
    _inferenceGeneration++;
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    prediction = null;
    islStabilizedLabel = null;
    pendingCandidate = null;
    topSignMatches = const [];
    _safeNotifyListeners();

    if (_mode == GestureRecognitionMode.isl) {
      await _ensureIslLoaded(modeGen);
    }
  }

  Future<void> setAslTaskMode(AslTaskMode nextTaskMode) async {
    if (_disposed || _aslTaskMode == nextTaskMode) return;
    _aslTaskMode = nextTaskMode;
    final modeGen = ++_generation;
    _inferenceGeneration++;
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    prediction = null;
    islStabilizedLabel = null;
    pendingCandidate = null;
    topSignMatches = const [];
    _safeNotifyListeners();

    if (_mode == GestureRecognitionMode.asl) {
      await _ensureIslLoaded(modeGen);
    }
  }

  Future<void> _ensureIslLoaded(int expectedGeneration) async {
    if (_disposed) return;
    if (_islLoadInFlight != null) {
      await _islLoadInFlight;
      if (_disposed || expectedGeneration != _generation) return;
    }
    if (!_isSignLanguageMode) return;
    if (_isPrototypeModeActive) {
      final protoService = _activeProtoService;
      if (protoService == null || protoService.isAvailable) return;
      final loadFuture = protoService.load().then((_) {});
      _islLoadInFlight = loadFuture;
      try {
        await loadFuture;
      } finally {
        if (identical(_islLoadInFlight, loadFuture)) {
          _islLoadInFlight = null;
        }
      }
      if (_disposed || expectedGeneration != _generation) return;
      _safeNotifyListeners();
      return;
    }

    final service = _activeSignService;
    if (service.isAvailable) return;
    final loadFuture = service.load().then((_) {});
    _islLoadInFlight = loadFuture;
    try {
      await loadFuture;
    } finally {
      if (identical(_islLoadInFlight, loadFuture)) {
        _islLoadInFlight = null;
      }
    }
    if (_disposed || expectedGeneration != _generation) return;
    _safeNotifyListeners();
  }

  String? _consumePendingCandidate() {
    if (_disposed) return null;
    final candidate = pendingCandidate?.trim();
    if (candidate == null || candidate.isEmpty) return null;
    final formatted = formatSignLabel(candidate);
    _pushCompositionSnapshot();
    _composedTokens.add(formatted);
    pendingCandidate = null;
    _safeNotifyListeners();
    return formatted;
  }

  /// Appends [pendingCandidate] to composed text and clears [pendingCandidate].
  void confirmCandidateSign() {
    _consumePendingCandidate();
  }

  /// Confirms [pendingCandidate] into composed text and immediately speaks it
  /// aloud via [AppVoice.speakNow]. Unstable predictions are never auto-spoken.
  Future<void> confirmAndSpeakCandidateSign({double rate = 1.0}) async {
    final confirmed = _consumePendingCandidate();
    if (confirmed == null) return;
    recordSignerTurn(confirmed);
    await AppVoice.speakNow(confirmed, rate: rate);
  }

  /// Confirms a specific sign candidate (such as one of the Top-3 prototype
  /// matches) directly into composed text and optionally speaks it aloud.
  void confirmSpecificCandidate(
    String label, {
    bool speak = false,
    double rate = 1.0,
  }) {
    if (_disposed) return;
    final trimmed = label.trim();
    if (trimmed.isEmpty) return;
    final formatted = formatSignLabel(trimmed);
    _pushCompositionSnapshot();
    _composedTokens.add(formatted);
    pendingCandidate = null;
    _safeNotifyListeners();
    if (speak) {
      recordSignerTurn(formatted);
      unawaited(AppVoice.speakNow(formatted, rate: rate));
    }
  }

  /// Records a confirmed/spoken signer message into the Two-Way Bridge thread.
  void recordSignerTurn(String text) {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _appendBridgeTurn(
      role: 'signer',
      text: trimmed,
      languageTag: _mode == GestureRecognitionMode.asl ? 'ASL' : 'ISL',
    );
    _safeNotifyListeners();
  }

  /// Starts listening to a hearing speaker via microphone for live captions and
  /// sign reference lookup inside GestureMind.
  Future<void> startHearingVoiceReply() async {
    if (_disposed || isHearingMicListening) return;
    hearingMicError = null;
    hearingLiveTranscript = '';
    _committedCurrentTranscript = false;
    _safeNotifyListeners();

    final granted = await _microphonePermission();
    if (_disposed) return;
    if (!granted) {
      hearingMicError =
          'Microphone permission was denied. Allow microphone access to transcribe hearing speech.';
      isHearingMicListening = false;
      _safeNotifyListeners();
      return;
    }

    try {
      final ok = _speechRecognizer.isAvailable
          ? true
          : await _speechRecognizer.initialize();
      if (_disposed) return;
      if (!ok) {
        hearingMicError =
            'Speech recognition is not available on this device.';
        isHearingMicListening = false;
        _safeNotifyListeners();
        return;
      }
      await _speechRecognizer.start();
      if (_disposed) return;
      isHearingMicListening = true;
      _safeNotifyListeners();
    } catch (error) {
      if (_disposed) return;
      isHearingMicListening = false;
      hearingMicError = 'Could not start speech recognition: $error';
      _safeNotifyListeners();
    }
  }

  /// Stops microphone listening and commits any pending live transcript into
  /// [bridgeTurns] as a `'speaker'` turn.
  Future<void> stopHearingVoiceReply() async {
    if (_disposed) return;
    if (isHearingMicListening) {
      try {
        await _speechRecognizer.stop();
      } catch (_) {
        // Best-effort stop; transcript finalization still completes.
      }
      if (_disposed) return;
    }
    isHearingMicListening = false;
    final trimmed = hearingLiveTranscript.trim();
    if (trimmed.isNotEmpty && !_committedCurrentTranscript) {
      _appendBridgeTurn(role: 'speaker', text: trimmed, languageTag: 'EN');
      _committedCurrentTranscript = true;
    }
    _safeNotifyListeners();
  }

  void clearBridgeTurns() {
    if (_disposed) return;
    _bridgeTurns.clear();
    hearingLiveTranscript = '';
    hearingMicError = null;
    _committedCurrentTranscript = false;
    _safeNotifyListeners();
  }

  void _appendBridgeTurn({
    required String role,
    required String text,
    required String languageTag,
  }) {
    _bridgeTurns.add(
      BridgeTurn(
        role: role,
        text: text,
        timestamp: _now(),
        languageTag: languageTag,
      ),
    );
    while (_bridgeTurns.length > _maxBridgeTurns) {
      _bridgeTurns.removeAt(0);
    }
  }

  void _onHearingSpeechResult(SpeechEvent event) {
    if (_disposed) return;
    hearingLiveTranscript = event.text;
    final trimmed = event.text.trim();
    if (event.finalResult) {
      if (trimmed.isNotEmpty && !_committedCurrentTranscript) {
        _appendBridgeTurn(role: 'speaker', text: trimmed, languageTag: 'EN');
        _committedCurrentTranscript = true;
      }
    } else {
      _committedCurrentTranscript = false;
    }
    _safeNotifyListeners();
  }

  void _onHearingSpeechError(String error) {
    if (_disposed || !isHearingMicListening) return;
    isHearingMicListening = false;
    hearingMicError = 'Speech recognition failed: $error';
    _safeNotifyListeners();
  }

  void _onHearingSpeechStatus(String recognizerStatus) {
    if (_disposed) return;
    if ((recognizerStatus == 'notListening' || recognizerStatus == 'done') &&
        isHearingMicListening) {
      isHearingMicListening = false;
      final trimmed = hearingLiveTranscript.trim();
      if (trimmed.isNotEmpty && !_committedCurrentTranscript) {
        _appendBridgeTurn(role: 'speaker', text: trimmed, languageTag: 'EN');
        _committedCurrentTranscript = true;
      }
      _safeNotifyListeners();
    }
  }

  /// Dismisses [pendingCandidate] without appending it.
  void dismissCandidateSign() {
    if (_disposed || pendingCandidate == null) return;
    pendingCandidate = null;
    _safeNotifyListeners();
  }

  /// Appends a sign token (word, letter, or number) directly to composed text.
  void appendComposedToken(String token) {
    if (_disposed) return;
    final trimmed = token.trim();
    if (trimmed.isEmpty) return;
    _pushCompositionSnapshot();
    _composedTokens.add(trimmed);
    _safeNotifyListeners();
  }

  /// Inserts a space separator token into the composed ISL text.
  void insertSpace() {
    if (_disposed) return;
    if (_composedTokens.isEmpty || _composedTokens.last == ' ') return;
    _pushCompositionSnapshot();
    _composedTokens.add(' ');
    _safeNotifyListeners();
  }

  /// Removes the most recent token from the composed ISL text.
  void backspace() {
    if (_disposed || _composedTokens.isEmpty) return;
    _pushCompositionSnapshot();
    _composedTokens.removeLast();
    _safeNotifyListeners();
  }

  /// Reverts the last composed text mutation.
  void undoComposition() {
    if (_disposed || _compositionHistory.isEmpty) return;
    final previous = _compositionHistory.removeLast();
    _composedTokens
      ..clear()
      ..addAll(previous);
    _safeNotifyListeners();
  }

  /// Clears all composed ISL tokens and any pending candidate sign.
  void clearComposition() {
    if (_disposed) return;
    if (_composedTokens.isEmpty && pendingCandidate == null) return;
    if (_composedTokens.isNotEmpty) {
      _pushCompositionSnapshot();
      _composedTokens.clear();
    }
    pendingCandidate = null;
    _safeNotifyListeners();
  }

  void _pushCompositionSnapshot() {
    _compositionHistory.add(List<String>.of(_composedTokens));
    while (_compositionHistory.length > _maxCompositionHistory) {
      _compositionHistory.removeAt(0);
    }
  }

  Future<MlpEngine> _loadEngine() async {
    final injected = _engine;
    if (injected != null) return injected;
    final loader = _engineLoader;
    if (loader != null) return loader();
    final source = await rootBundle.loadString('assets/models/hagridv2-singlehand-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  void _setInitialFrameMetrics(
    CameraDescription description,
    DeviceOrientation deviceOrientation,
  ) {
    final isFront = description.lensDirection == CameraLensDirection.front;
    frameRotation = uprightRotationDegrees(
      sensorOrientation: description.sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: deviceOrientation,
    );
    frameMirrored = previewIsMirrored(isFrontCamera: isFront);
    frameSize = null;
  }

  Future<void> _disposeInitArtifacts(
    GestureCameraSession? camera,
    HandLandmarkerSession? landmarker,
  ) async {
    if (camera != null) {
      try {
        if (camera.isStreamingImages) {
          await camera.stopImageStream();
        }
      } catch (_) {}
      try {
        await camera.dispose();
      } catch (_) {}
    }
    if (landmarker != null) {
      try {
        await landmarker.dispose();
      } catch (_) {}
    }
  }

  Future<void> start() async {
    if (_disposed ||
        status == GestureMindStatus.starting ||
        status == GestureMindStatus.running) {
      return;
    }
    status = GestureMindStatus.starting;
    errorMessage = null;
    errorCode = null;
    final lifecycleGen = ++_lifecycleGeneration;
    _generation++;
    _inferenceGeneration++;
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _lastFeedbackAt = null;
    _frameMetadata.clear();
    handCount = 0;
    rejectedTwoHands = 0;
    rejectedFrames = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    topSignMatches = const [];
    frameSize = null;
    frameRotation = 0;
    frameMirrored = false;
    _safeNotifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      status = GestureMindStatus.unsupported;
      errorMessage = 'GestureMind live recognition is only verified on Android in this build.';
      _safeNotifyListeners();
      return;
    }

    final swCamera = Stopwatch()..start();
    final swModel = Stopwatch()..start();
    GestureCameraSession? createdCamera;
    HandLandmarkerSession? createdLandmarker;
    try {
      final permissionGranted = await _cameraPermission();
      if (_disposed || lifecycleGen != _lifecycleGeneration) return;
      if (!permissionGranted) {
        status = GestureMindStatus.error;
        errorCode = 'permission';
        errorMessage =
            'Camera permission was denied. Allow camera access in system settings to use GestureMind.';
        _safeNotifyListeners();
        return;
      }

      final cameras = await _enumerateCameras();
      if (_disposed || lifecycleGen != _lifecycleGeneration) return;
      if (cameras.isEmpty) {
        status = GestureMindStatus.error;
        errorCode = 'camera';
        errorMessage = 'No camera was found on this device.';
        _safeNotifyListeners();
        return;
      }
      _cameras = cameras;
      _cameraIndex = cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (_cameraIndex < 0) _cameraIndex = 0;
      final selected = cameras[_cameraIndex];

      // Preload the active mode's model in parallel with camera initialization
      // and HandLandmarker creation so first-hand inference has no extra latency.
      final modelFuture = (_isSignLanguageMode
              ? (_isPrototypeModeActive
                  ? (_activeProtoService?.load().then((_) {}) ?? Future<void>.value())
                  : _activeSignService.load().then((_) {}))
              : (_engineCache ??= _loadEngine()).then((engine) {
                  _loadedEngine = engine;
                }))
          .whenComplete(() {
        swModel.stop();
        _scheduler.modelLoadMs = swModel.elapsedMilliseconds;
      });
      final camera = _cameraFactory(selected);
      createdCamera = camera;
      final landmarkerFuture = _landmarkerFactory().then((landmarker) {
        createdLandmarker = landmarker;
        return landmarker;
      });

      await Future.wait<void>([
        camera.initialize().whenComplete(() {
          swCamera.stop();
          _scheduler.cameraInitMs = swCamera.elapsedMilliseconds;
        }),
        landmarkerFuture,
        modelFuture,
      ]);

      if (_disposed || lifecycleGen != _lifecycleGeneration) {
        await _disposeInitArtifacts(createdCamera, createdLandmarker);
        return;
      }

      _camera = camera;
      createdCamera = null;
      _landmarker = createdLandmarker;
      createdLandmarker = null;
      _results = _landmarker!.results.listen(_onResult, onError: _onResultError);

      _scheduler.resetSession(preserveInitTimings: true);
      _clock = Stopwatch()..start();
      _lastTimestamp = -1;
      _setInitialFrameMetrics(selected, camera.deviceOrientation);
      await camera.startImageStream(_onFrame);

      if (_disposed || lifecycleGen != _lifecycleGeneration) {
        await _releaseResources();
        return;
      }

      _cameraStarted = true;
      status = GestureMindStatus.running;
      _safeNotifyListeners();
    } catch (error) {
      await _disposeInitArtifacts(createdCamera, createdLandmarker);
      await _releaseResources();
      if (_disposed || lifecycleGen != _lifecycleGeneration) return;
      _engineCache = null;
      _loadedEngine = null;
      status = GestureMindStatus.error;
      errorCode = error is ManifestFormatException ? 'model' : 'camera';
      errorMessage = 'Could not start the camera pipeline: $error';
      _safeNotifyListeners();
    }
  }

  void _onFrame(CameraImage image) {
    final landmarker = _landmarker;
    final camera = _camera;
    if (_disposed || landmarker == null || camera == null) return;
    if (status != GestureMindStatus.running) return;

    final now = _now();
    // Bounded latest-frame adaptive gate: drop busy or throttled frames BEFORE
    // paying YUV->RGB conversion or platform/isolate transfer overhead.
    final decision = _scheduler.evaluateIncoming(now);
    if (decision != FrameDispatchDecision.dispatchNow) {
      return;
    }

    final sensorOrientation = camera.description.sensorOrientation;
    final isFront = camera.description.lensDirection == CameraLensDirection.front;
    final rotation = uprightRotationDegrees(
      sensorOrientation: sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: camera.deviceOrientation,
    );
    final size = Size(image.width.toDouble(), image.height.toDouble());
    final mirrored = previewIsMirrored(isFrontCamera: isFront);

    var timestamp = _clock.elapsedMilliseconds;
    if (timestamp <= _lastTimestamp) timestamp = _lastTimestamp + 1;
    timestamp = _scheduler.nextMonotonicTimestamp(timestamp);
    _lastTimestamp = timestamp;

    try {
      final swConvert = Stopwatch()..start();
      final maxDim = _scheduler.emaInferenceMs > 90.0 ? 480 : 640;
      if (image.format.group == ImageFormatGroup.yuv420 &&
          image.planes.length == 3) {
        final requiredCap = image.width * image.height * 3;
        if (_reusableRgbBuffer == null ||
            _reusableRgbBuffer!.length < requiredCap) {
          _reusableRgbBuffer = Uint8List(requiredCap);
        }
      }
      final visionImage = visionImageFromCameraImage(
        image,
        reusableRgbBuffer: _reusableRgbBuffer,
        maxDimension: maxDim,
      );
      swConvert.stop();
      frameSize = size;
      frameRotation = rotation;
      frameMirrored = mirrored;
      _frameMetadata[timestamp] = _FrameMetadata(
        size: size,
        rotation: rotation,
        mirrored: mirrored,
      );
      while (_frameMetadata.length > _maxFrameMetadataEntries) {
        _frameMetadata.remove(_frameMetadata.keys.first);
      }
      _scheduler.markDispatched(
        timestampMs: timestamp,
        now: now,
        conversionMs: swConvert.elapsedMicroseconds / 1000.0,
      );
      landmarker.detectAsync(
        visionImage,
        timestampMilliseconds: timestamp,
        rotationDegrees: rotation,
      );
    } catch (_) {
      _frameMetadata.remove(timestamp);
      _scheduler.markDispatchFailed();
      rejectedFrames++; // Drop this frame; the stream keeps running.
    }
  }

  void _notifyThrottled({bool forcePredictionSync = false}) {
    if (_disposed) return;
    _publishOverlayAndPrediction();
    final now = _now();
    if (forcePredictionSync ||
        now.difference(_lastUiUpdate) >= const Duration(milliseconds: 100)) {
      _lastUiUpdate = now;
      notifyListeners();
    }
  }

  void _onResult(HandLandmarkerResult result) {
    if (_disposed || status != GestureMindStatus.running) return;

    final now = _now();
    final swFeature = Stopwatch()..start();
    final ts = result.timestampMilliseconds;
    if (!_scheduler.completeResult(timestampMs: ts, now: now)) {
      if (ts != null) {
        _frameMetadata.remove(ts);
      }
      return;
    }

    final meta = ts != null ? _frameMetadata.remove(ts) : null;
    if (ts != null) {
      _frameMetadata.removeWhere((key, _) => key < ts);
    }
    final rotation = meta?.rotation ?? frameRotation;
    final mirrored = meta?.mirrored ?? frameMirrored;
    if (meta != null) {
      frameSize = meta.size;
      frameRotation = meta.rotation;
      frameMirrored = meta.mirrored;
    }

    if (_isSignLanguageMode) {
      _onIslResult(result, ts: ts, rotation: rotation);
      swFeature.stop();
      _scheduler.lastFeatureMs = swFeature.elapsedMicroseconds / 1000.0;
      return;
    }

    final hands = result.handLandmarks;
    handCount = hands.length;
    if (hands.length > 1) {
      _inferenceGeneration++;
      _lastFeatures = null;
      rejectedTwoHands++;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      _notifyThrottled();
      return;
    }
    if (hands.isEmpty) {
      _inferenceGeneration++;
      _lastFeatures = null;
      _lastFeedbackLabel = null;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      _notifyThrottled();
      return;
    }

    final hand = hands.first;
    final features = flattenHandLandmarks(
      hand,
      rotationDegrees: rotation,
      mirror: mirrored,
    );
    if (features == null) {
      _inferenceGeneration++;
      _lastFeatures = null;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      rejectedFrames++;
      _notifyThrottled();
      return;
    }

    overlayLandmarks = hand;
    overlayHands = List<List<NormalizedLandmark>>.unmodifiable([hand]);
    _lastFeatures = features;
    final sessionGen = _generation;
    final inferenceGen = ++_inferenceGeneration;

    final loaded = _loadedEngine;
    if (loaded != null) {
      _applyPrediction(loaded, features);
      swFeature.stop();
      _scheduler.lastFeatureMs = swFeature.elapsedMicroseconds / 1000.0;
      return;
    }

    _engineCache ??= _loadEngine();
    _engineCache!.then((engine) {
      _loadedEngine = engine;
      if (_disposed ||
          sessionGen != _generation ||
          inferenceGen != _inferenceGeneration ||
          status != GestureMindStatus.running) {
        return;
      }
      _applyPrediction(engine, features);
    }).catchError((Object error) {
      if (_disposed || sessionGen != _generation) return;
      _lifecycleGeneration++;
      _generation++;
      _engineCache = null;
      _loadedEngine = null;
      _frameMetadata.clear();
      _lastFeatures = null;
      handCount = 0;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      status = GestureMindStatus.error;
      errorCode = 'model';
      errorMessage = 'Inference failed: $error';
      _safeNotifyListeners();
      unawaited(_releaseResources());
    });
  }

  void _onIslResult(
    HandLandmarkerResult result, {
    required int? ts,
    required int rotation,
  }) {
    final hands = result.handLandmarks;
    final observations = HandObservation.fromResult(result);
    final bimanual = _bimanualExtractor.extract(
      observations,
      rotationDegrees: rotation,
    );

    if (observations.isNotEmpty && bimanual == null) {
      _inferenceGeneration++;
      _lastFeatures = null;
      handCount = hands.length;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      islStabilizedLabel = null;
      topSignMatches = const [];
      rejectedFrames++;
      _notifyThrottled();
      return;
    }

    final validHands = hands.take(2).toList(growable: false);
    handCount = hands.length;
    overlayHands = List<List<NormalizedLandmark>>.unmodifiable(validHands);
    overlayLandmarks = validHands.isNotEmpty ? validHands.first : null;

    var islTs = ts ?? (_clock.isRunning ? _clock.elapsedMilliseconds : 0);
    if (islTs <= _lastIslTimestamp) {
      islTs = _lastIslTimestamp + 1;
    }
    _lastIslTimestamp = islTs;

    final features = bimanual?.features ??
        List<double>.filled(BimanualFeatureExtractor.featureDim, 0.0);
    _temporalBuffer.push(
      features: features,
      timestampMs: islTs,
      hasHands: bimanual?.hasAnyHand ?? false,
    );
    _lastFeatures = features;
    _inferenceGeneration++;

    if (!activeSignModelAvailable) {
      if (islModelAvailability == IslModelAvailability.unknown) {
        unawaited(_ensureIslLoaded(_generation));
      }
      // Never substitute HaGRIDv2 generic gesture outputs for ISL or ASL.
      prediction = null;
      islStabilizedLabel = null;
      topSignMatches = const [];
      _notifyThrottled();
      return;
    }

    if (!(bimanual?.hasAnyHand ?? false)) {
      _signStabilizer.observe(label: null);
      prediction = null;
      islStabilizedLabel = null;
      topSignMatches = const [];
      _notifyThrottled();
      return;
    }

    final GesturePrediction? rawPrediction;
    if (_isPrototypeModeActive) {
      final protoService = _activeProtoService;
      final protoPred = protoService?.classify(
        _temporalBuffer.sequence(),
        topK: 3,
        threshold: confidenceThreshold,
      );
      topSignMatches = protoPred?.matches ?? const [];
      rawPrediction = _predictionFromPrototype(protoPred);
    } else {
      topSignMatches = const [];
      rawPrediction = _activeSignService.classify(
        frameFeatures: features,
        sequence: _temporalBuffer.sequence(),
        threshold: confidenceThreshold,
      );
    }
    prediction = rawPrediction;
    final stabilized = _signStabilizer.observePrediction(rawPrediction);
    islStabilizedLabel = stabilized.confirmedLabel;
    if (stabilized.newlyConfirmed && stabilized.confirmedLabel != null) {
      pendingCandidate = stabilized.confirmedLabel;
      AppFeedback.light();
    }
    // Never auto-speak unstable sign predictions; user speaks or confirms on demand.
    _notifyThrottled();
  }

  GesturePrediction? _predictionFromPrototype(IslPrototypePrediction? pred) {
    if (pred == null) return null;
    final top = pred.topMatch;
    return GesturePrediction(
      label: pred.label,
      confidence: (top?.similarity ?? 0.0).clamp(0.0, 1.0),
      probabilities: [
        for (final m in pred.matches) m.similarity.clamp(0.0, 1.0),
      ],
      unknown: pred.unknown,
      labels: [
        for (final m in pred.matches) m.label,
      ],
      threshold: pred.threshold,
    );
  }

  void _applyPrediction(MlpEngine engine, List<double> features) {
    final result = engine.classify(
      features,
      threshold: confidenceThreshold,
      negativeLabels: negativeLabels,
    );
    prediction = result;
    if (!result.unknown) {
      final now = _now();
      final labelChanged = result.label != _lastFeedbackLabel;
      final cooldownElapsed = _lastFeedbackAt == null ||
          now.difference(_lastFeedbackAt!) >= _feedbackCooldown;
      if (labelChanged || cooldownElapsed) {
        _lastFeedbackLabel = result.label;
        _lastFeedbackAt = now;
        AppFeedback.light();
        if (_autoSpeakGeneric) {
          final spoken = result.label.replaceAll('_', ' ');
          unawaited(
            AppVoice.announce(
              'Gesture $spoken',
              announceKey: result.label,
              cooldown: _feedbackCooldown,
            ),
          );
        }
      }
    }
    _notifyThrottled();
  }

  void _onResultError(Object error) {
    if (_disposed || status != GestureMindStatus.running) return;
    _scheduler.clearInFlightOnError();
    _lifecycleGeneration++;
    _generation++;
    _inferenceGeneration++;
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _frameMetadata.clear();
    _lastFeatures = null;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    topSignMatches = const [];
    status = GestureMindStatus.error;
    errorCode = 'detector';
    errorMessage = 'Hand detection failed: $error';
    _safeNotifyListeners();
    unawaited(_releaseResources());
  }

  /// Switches between the front and back cameras while inference continues.
  Future<void> switchCamera() async {
    if (_disposed || !canSwitchCamera || status != GestureMindStatus.running) return;
    final lifecycleGen = ++_lifecycleGeneration;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: true);
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _frameMetadata.clear();
    frameRotation = 0;
    frameMirrored = false;
    frameSize = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    topSignMatches = const [];
    prediction = null;
    handCount = 0;

    final old = _camera;
    _camera = null;
    _cameraStarted = false;
    _safeNotifyListeners();

    try {
      if (old != null && old.isStreamingImages) {
        await old.stopImageStream();
      }
    } catch (_) {
      // Best-effort; disposal below still happens.
    }
    try {
      await old?.dispose();
    } catch (_) {
      // Camera may already be gone.
    }
    if (_disposed || lifecycleGen != _lifecycleGeneration) return;

    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    final selected = _cameras[_cameraIndex];
    GestureCameraSession? nextCamera;
    try {
      final camera = _cameraFactory(selected);
      nextCamera = camera;
      await camera.initialize();
      if (_disposed || lifecycleGen != _lifecycleGeneration) {
        await _disposeInitArtifacts(camera, null);
        return;
      }
      _setInitialFrameMetrics(selected, camera.deviceOrientation);
      await camera.startImageStream(_onFrame);
      if (_disposed || lifecycleGen != _lifecycleGeneration) {
        await _disposeInitArtifacts(camera, null);
        return;
      }
      _camera = camera;
      _cameraStarted = true;
      _safeNotifyListeners();
    } catch (error) {
      await _disposeInitArtifacts(nextCamera, null);
      if (_disposed || lifecycleGen != _lifecycleGeneration) return;
      status = GestureMindStatus.error;
      errorCode = 'camera';
      errorMessage = 'Could not switch camera: $error';
      _safeNotifyListeners();
      unawaited(_releaseResources());
    }
  }

  void cycleConfidenceThreshold() {
    if (_disposed) return;
    final index = _thresholds.indexOf(confidenceThreshold);
    confidenceThreshold = _thresholds[(index + 1) % _thresholds.length];
    final features = _lastFeatures;
    if (_isSignLanguageMode) {
      if (_isPrototypeModeActive) {
        final protoService = _activeProtoService;
        if (features != null &&
            protoService != null &&
            protoService.isAvailable &&
            handCount > 0) {
          final protoPred = protoService.classify(
            _temporalBuffer.sequence(),
            topK: 3,
            threshold: confidenceThreshold,
          );
          topSignMatches = protoPred?.matches ?? const [];
          prediction = _predictionFromPrototype(protoPred);
        }
      } else {
        final activeSign = _activeSignService;
        if (features != null && activeSign.isAvailable && handCount > 0) {
          prediction = activeSign.classify(
            frameFeatures: features,
            sequence: _temporalBuffer.sequence(),
            threshold: confidenceThreshold,
          );
        }
      }
    } else {
      final engine = _loadedEngine;
      if (features != null && engine != null) {
        prediction = engine.classify(
          features,
          threshold: confidenceThreshold,
          negativeLabels: negativeLabels,
        );
      }
    }
    _safeNotifyListeners();
  }

  Future<void> stop() async {
    if (_disposed ||
        status == GestureMindStatus.idle ||
        status == GestureMindStatus.stopping) {
      return;
    }
    status = GestureMindStatus.stopping;
    _lifecycleGeneration++;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: true);
    _temporalBuffer.reset();
    _signStabilizer.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _frameMetadata.clear();
    _safeNotifyListeners();
    await _releaseResources();
    _reusableRgbBuffer = null;
    unawaited(AppVoice.stop());
    if (_disposed) return;
    status = GestureMindStatus.idle;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    topSignMatches = const [];
    frameSize = null;
    frameRotation = 0;
    frameMirrored = false;
    _safeNotifyListeners();
  }

  Future<void> _releaseResources() async {
    await _results?.cancel();
    _results = null;
    final camera = _camera;
    _camera = null;
    if (camera != null) {
      try {
        if (_cameraStarted && camera.isStreamingImages) {
          await camera.stopImageStream();
        }
      } catch (_) {
        // Stopping the stream is best-effort; disposal continues either way.
      }
      try {
        await camera.dispose();
      } catch (_) {
        // Camera may already be gone after a failed start.
      }
    }
    _cameraStarted = false;
    final landmarker = _landmarker;
    _landmarker = null;
    try {
      await landmarker?.dispose();
    } catch (_) {
      // Task may never have been opened.
    }
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      unawaited(AppVoice.stop());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      // Never keep a camera stream or MediaPipe task alive in the background.
      // The user must explicitly start assistance again on return.
      if (status == GestureMindStatus.running || status == GestureMindStatus.starting) {
        unawaited(stop());
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycleGeneration++;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: false);
    _reusableRgbBuffer = null;
    _temporalBuffer.cancel();
    _signStabilizer.reset();
    _frameMetadata.clear();
    _lifecycleListener.dispose();
    overlayListenable.dispose();
    predictionListenable.dispose();
    performanceListenable.dispose();
    unawaited(_speechResultSub.cancel());
    unawaited(_speechErrorSub.cancel());
    unawaited(_speechStatusSub.cancel());
    unawaited(_speechRecognizer.dispose());
    unawaited(_releaseResources());
    super.dispose();
  }

  @visibleForTesting
  void processFrameForTest(CameraImage image) => _onFrame(image);

  @visibleForTesting
  void processResultForTest(HandLandmarkerResult result) => _onResult(result);

  @visibleForTesting
  void processResultErrorForTest(Object error) => _onResultError(error);

  @visibleForTesting
  void handleLifecycleForTest(AppLifecycleState state) => _onLifecycle(state);

  @visibleForTesting
  void resetEngineCacheForTest() {
    _engineCache = null;
    _loadedEngine = null;
  }

  @visibleForTesting
  void setPendingCandidateForTest(String? candidate) {
    if (_disposed) return;
    pendingCandidate = candidate;
    islStabilizedLabel = candidate;
    _safeNotifyListeners();
  }

  Future<MlpEngine>? _engineCache;
  MlpEngine? _loadedEngine;
}
