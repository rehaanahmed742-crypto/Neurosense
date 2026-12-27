import 'dart:async';
import 'dart:ui' as ui;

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
import '../data/continuous_translation_service.dart';
import '../data/cloud_isl_service.dart';
import '../data/open_vocab_isl_service.dart';
import '../data/ishara_word_service.dart';
import '../data/isl_inference_service.dart';
import '../data/isl_prototype_service.dart';
import '../domain/continuous_sign_segmenter.dart';
import '../domain/frame_scheduler.dart';
import '../domain/landmark_features.dart';
import '../domain/multi_hand_landmarks.dart';
import '../domain/multimodal_sign_features.dart';
import '../domain/temporal_landmark_buffer.dart';
import '../domain/temporal_sign_stabilizer.dart';
import 'preview_transform.dart';

enum GestureMindStatus { idle, starting, running, stopping, error, unsupported }

enum GestureRecognitionMode { genericGestures, islConversation, isl, asl }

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
  DeviceOrientation get deviceOrientation =>
      _controller.value.deviceOrientation;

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

/// Narrow upper-body pose session so offline holistic features can be tested
/// without a native MediaPipe runtime.
abstract class PoseLandmarkerSession {
  Stream<PoseLandmarkerResult> get results;
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  });
  Future<void> dispose();
}

class _RealPoseLandmarkerSession implements PoseLandmarkerSession {
  _RealPoseLandmarkerSession(this._landmarker);

  final PoseLandmarker _landmarker;

  @override
  Stream<PoseLandmarkerResult> get results => _landmarker.results;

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
    this.pendingCandidateRecord,
    this.topSignMatches = const [],
    this.activeSignModelAvailable = false,
    this.islModelAvailability = IslModelAvailability.unknown,
    this.islModelVersion,
    this.confidenceThreshold = 0.45,
    this.liveSubtitle = const LiveSubtitleState(),
    this.signingPhase = ContinuousSigningPhase.idle,
  });

  final GesturePrediction? prediction;
  final String? islStabilizedLabel;
  final String? pendingCandidate;
  final SignCandidate? pendingCandidateRecord;
  final List<IslPrototypeMatch> topSignMatches;
  final bool activeSignModelAvailable;
  final IslModelAvailability islModelAvailability;
  final String? islModelVersion;
  final double confidenceThreshold;
  final LiveSubtitleState liveSubtitle;
  final ContinuousSigningPhase signingPhase;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is GesturePredictionState &&
            identical(other.prediction, prediction) &&
            other.islStabilizedLabel == islStabilizedLabel &&
            other.pendingCandidate == pendingCandidate &&
            other.pendingCandidateRecord == pendingCandidateRecord &&
            listEquals(other.topSignMatches, topSignMatches) &&
            other.activeSignModelAvailable == activeSignModelAvailable &&
            other.islModelAvailability == islModelAvailability &&
            other.islModelVersion == islModelVersion &&
            other.confidenceThreshold == confidenceThreshold &&
            other.liveSubtitle == liveSubtitle &&
            other.signingPhase == signingPhase);
  }

  @override
  int get hashCode => Object.hash(
        prediction,
        islStabilizedLabel,
        pendingCandidate,
        pendingCandidateRecord,
        Object.hashAll(topSignMatches),
        activeSignModelAvailable,
        islModelAvailability,
        islModelVersion,
        confidenceThreshold,
        liveSubtitle,
        signingPhase,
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
    Future<PoseLandmarkerSession> Function()? poseLandmarkerFactory,
    DateTime Function()? clock,
    this.confidenceThreshold = 0.45,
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
    MultimodalSignFeatureExtractor? multimodalExtractor,
    ContinuousSignSegmenter? continuousSegmenter,
    ContinuousIslTranslationService? continuousTranslationService,
    IsharaWordService? isharaWordService,
    CloudIslService Function(String baseUrl, String token)? cloudServiceFactory,
    OpenVocabIslService Function(String baseUrl, String token)?
        openVocabServiceFactory,
    Future<Uint8List?> Function(CameraImage image)? cloudFrameEncoder,
    int Function()? cloudClockMs,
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
        _poseLandmarkerFactory = poseLandmarkerFactory ??
            _defaultPoseLandmarkerFactory,
        _poseFactoryProvided = poseLandmarkerFactory != null,
        _now = clock ?? DateTime.now,
        _islService = islService ?? IslInferenceService(),
        _islTemporalService = islTemporalService ??
            IslInferenceService(
                assetPath: IslInferenceService.defaultTemporalAssetPath),
        _aslService = aslService ??
            IslInferenceService(
                assetPath: IslInferenceService.defaultAslAssetPath),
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
        _multimodalBuffer = TemporalLandmarkBuffer(
          maxFrames: 240,
          featureDim: MultimodalSignFeatureExtractor.featureDim,
        ),
        _signStabilizer = signStabilizer ??
            TemporalSignStabilizer(
              windowSize: 5,
              requiredConsensus: 2,
              noSignResetCount: 3,
            ),
        _bimanualExtractor =
            bimanualExtractor ?? const BimanualFeatureExtractor(),
        _multimodalExtractor =
            multimodalExtractor ?? const MultimodalSignFeatureExtractor(),
        _continuousSegmenter = continuousSegmenter ?? ContinuousSignSegmenter(),
        _continuousTranslationService =
            continuousTranslationService ?? ContinuousIslTranslationService(),
        _isharaWordService = isharaWordService ?? IsharaWordService(),
        _cloudServiceFactory = cloudServiceFactory,
        _openVocabServiceFactory = openVocabServiceFactory,
        _cloudFrameEncoder = cloudFrameEncoder,
        _cloudClockMs = cloudClockMs,
        _mode = initialMode,
        _islTaskMode = initialIslTaskMode,
        _aslTaskMode = initialAslTaskMode {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    _speechResultSub = _speechRecognizer.results.listen(_onHearingSpeechResult);
    _speechErrorSub = _speechRecognizer.errors.listen(_onHearingSpeechError);
    _speechStatusSub =
        _speechRecognizer.statuses.listen(_onHearingSpeechStatus);
  }

  static const Set<String> negativeLabels = {'no_gesture'};
  static const int _maxFrameMetadataEntries = 32;
  static const int _maxCompositionHistory = 40;
  static const int _maxBridgeTurns = 30;
  static const int _maxTranscriptEntries = 40;
  static const Duration _feedbackCooldown = Duration(milliseconds: 1500);
  static const Duration _livePartialTranslateInterval =
      Duration(milliseconds: 350);

  late final AppLifecycleListener _lifecycleListener;

  final MlpEngine? _engine;
  final Future<MlpEngine> Function()? _engineLoader;
  final Future<List<CameraDescription>> Function() _enumerateCameras;
  final Future<bool> Function() _cameraPermission;
  final Future<bool> Function() _microphonePermission;
  final GestureCameraSession Function(CameraDescription description)
      _cameraFactory;
  final Future<HandLandmarkerSession> Function() _landmarkerFactory;
  final Future<PoseLandmarkerSession> Function() _poseLandmarkerFactory;
  final bool _poseFactoryProvided;
  final DateTime Function() _now;
  final IslInferenceService _islService;
  final IslInferenceService _islTemporalService;
  final IslInferenceService _aslService;
  final IslPrototypeService _islProtoService;
  final IslPrototypeService _aslProtoService;
  final SpeechRecognizer _speechRecognizer;
  final TemporalLandmarkBuffer _temporalBuffer;
  final TemporalLandmarkBuffer _multimodalBuffer;
  final TemporalSignStabilizer _signStabilizer;
  final BimanualFeatureExtractor _bimanualExtractor;
  final MultimodalSignFeatureExtractor _multimodalExtractor;
  final ContinuousSignSegmenter _continuousSegmenter;
  final ContinuousIslTranslationService _continuousTranslationService;
  final IsharaWordService _isharaWordService;

  late final StreamSubscription<SpeechEvent> _speechResultSub;
  late final StreamSubscription<String> _speechErrorSub;
  late final StreamSubscription<String> _speechStatusSub;

  GestureRecognitionMode _mode;
  GestureRecognitionMode get mode => _mode;
  IslTaskMode _islTaskMode;
  IslTaskMode get islTaskMode => _islTaskMode;
  AslTaskMode _aslTaskMode;
  AslTaskMode get aslTaskMode => _aslTaskMode;
  bool get isConversationMode =>
      _mode == GestureRecognitionMode.islConversation;
  bool get _isSignLanguageMode =>
      _mode == GestureRecognitionMode.islConversation ||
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
  GestureMindPerformanceSnapshot get performanceSnapshot =>
      _scheduler.snapshot();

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
  PoseLandmarkerSession? _poseLandmarker;
  StreamSubscription<PoseLandmarkerResult>? _poseResults;
  UpperBodyPoseObservation? _latestPose;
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

  /// Immutable synchronized candidate ISL sign ready for explicit confirmation.
  SignCandidate? pendingCandidateRecord;

  /// Label of [pendingCandidateRecord], preserved for backwards compatibility.
  String? get pendingCandidate => pendingCandidateRecord?.label;

  int _candidateSequence = 0;

  /// Top-3 retrieved prototype matches when a prototype encoder mode is active.
  List<IslPrototypeMatch> topSignMatches = const [];

  /// Continuous ISL-to-English conversation state & user preferences.
  LiveSubtitleState liveSubtitle = const LiveSubtitleState();
  ContinuousSigningPhase signingPhase = ContinuousSigningPhase.idle;
  final List<ConversationTranscriptEntry> _conversationTranscript =
      <ConversationTranscriptEntry>[];
  final List<List<ConversationTranscriptEntry>> _transcriptUndoStack =
      <List<ConversationTranscriptEntry>>[];
  bool showRawSignTokens = false;
  bool autoFinalizeUtterances = true;

  /// When enabled, speech happens only AFTER the signer explicitly confirms a
  /// sentence. It never speaks an unverified model draft (P0 safety rule).
  bool autoSpeakConfirmedTranslation = false;
  bool experimentalSequenceAssist = false;

  /// The limited on-device model is the default; online processing needs consent.
  GestureIslEngine islEngine = GestureIslEngine.offline;
  bool cloudConsent = false;
  String cloudBaseUrl = 'http://127.0.0.1:8001';
  String cloudToken = '';
  String? cloudStatus;
  CloudIslService? _cloudService;
  final CloudIslService Function(String baseUrl, String token)?
      _cloudServiceFactory;
  OpenVocabIslService? _openVocabService;
  final OpenVocabIslService Function(String baseUrl, String token)?
      _openVocabServiceFactory;

  /// UI state for the signing-activity detector / translation status badges.
  bool signingDetected = false;
  bool translating = false;
  bool _poseAvailable = false;
  String get poseHealth => _poseAvailable ? 'Pose: OK' : 'Pose: unavailable';
  String get trackingHealth =>
      'Hands: $handCount/2 | ${islEngine == GestureIslEngine.openVocab ? 'Pose: not needed' : poseHealth}';
  OpenVocabTranslation? lastOpenVocabResult;

  /// On-device Ishara 315-word ISL recognizer state.
  bool isharaEnabled = true;
  bool isharaBusy = false;
  String isharaStatus = 'idle';
  List<IsharaWordPrediction> isharaWords = const [];
  final List<IsharaFrame> _isharaFrames = <IsharaFrame>[];
  Float32List? _latestPoseFrame;
  DateTime? _lastIsharaPrediction;

  final Future<Uint8List?> Function(CameraImage image)? _cloudFrameEncoder;
  final int Function()? _cloudClockMs;
  final List<({int timestampMs, Uint8List bytes})> _cloudFrames =
      <({int timestampMs, Uint8List bytes})>[];
  int? _lastCloudSampleMs;
  int? _lastCloudRequestMs;
  int _cloudGeneration = 0;
  bool _cloudInFlight = false;
  bool _cloudEncoding = false;

  // The server defaults to six requests per minute. Wait from the completion
  // of the preceding request so network delays cannot create a burst.
  static const int _cloudRequestIntervalMs = 10100;
  static const int _openVocabRequestIntervalMs = 3500;
  static const int _openVocabSampleIntervalMs = 200;
  static const int _openVocabMaxFrames = 6;
  int get _cloudNowMs => _cloudClockMs?.call() ?? _clock.elapsedMilliseconds;
  List<double>? _lastBimanualForMotion;
  String? _lastSpokenSubtitleKey;
  DateTime? _lastSpokenSubtitleAt;
  int _continuousGeneration = 0;
  bool _inFlightContinuousTranslate = false;
  DateTime? _lastPartialTranslateAt;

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

  bool get activeSignModelAvailable {
    if (isConversationMode) {
      return _continuousTranslationService.isAvailable;
    }
    return _isPrototypeModeActive
        ? (_activeProtoService?.isAvailable ?? false)
        : _activeSignService.isAvailable;
  }

  bool get islModelAvailable => activeSignModelAvailable;

  IslModelAvailability get islModelAvailability {
    if (isConversationMode) {
      return _continuousTranslationService.availability;
    }
    return _isPrototypeModeActive
        ? (_activeProtoService?.availability ??
            IslModelAvailability.unavailable)
        : _activeSignService.availability;
  }

  String? get islModelError {
    if (isConversationMode) {
      return _continuousTranslationService.errorMessage;
    }
    return _isPrototypeModeActive
        ? _activeProtoService?.errorMessage
        : _activeSignService.errorMessage;
  }

  String? get islModelVersion {
    if (isConversationMode) {
      return _continuousTranslationService.modelVersion;
    }
    return _isPrototypeModeActive
        ? _activeProtoService?.modelVersion
        : _activeSignService.modelVersion;
  }

  List<ConversationTranscriptEntry> get conversationTranscript =>
      List<ConversationTranscriptEntry>.unmodifiable(_conversationTranscript);
  bool get canUndoTranscript => _transcriptUndoStack.isNotEmpty;
  ContinuousIslTranslationService get continuousTranslationService =>
      _continuousTranslationService;
  int get temporalBufferedFrames =>
      isConversationMode ? _multimodalBuffer.length : _temporalBuffer.length;
  bool get temporalWindowValid => isConversationMode
      ? _multimodalBuffer.hasValidWindow
      : _temporalBuffer.hasValidWindow;

  List<BridgeTurn> get bridgeTurns =>
      List<BridgeTurn>.unmodifiable(_bridgeTurns);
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
          (token.length > 1 ||
              (prevNonSpace != null && prevNonSpace.length > 1));
      if (needsSpace) {
        buffer.write(' ');
      }
      buffer.write(token);
      prevNonSpace = token;
    }
    return buffer.toString();
  }

  static const _thresholds = [0.35, 0.45, 0.6, 0.75];

  static Future<bool> _defaultCameraPermission() async =>
      (await Permission.camera.request()).isGranted;

  static Future<bool> _defaultMicrophonePermission() async =>
      (await Permission.microphone.request()).isGranted;

  static GestureCameraSession _defaultCameraFactory(
      CameraDescription description) {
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
    final bytes =
        await rootBundle.load('assets/mediapipe/hand_landmarker.task');
    final landmarker = await HandLandmarker.create(
      HandLandmarkerOptions(
        modelBytes:
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        numHands:
            2, // Generic mode rejects two-hand frames; ISL mode uses both.
        runningMode: RunningMode.liveStream,
        delegate: Delegate.cpu,
      ),
    );
    return _RealHandLandmarkerSession(landmarker);
  }

  static Future<PoseLandmarkerSession> _defaultPoseLandmarkerFactory() async {
    final bytes =
        await rootBundle.load('assets/mediapipe/pose_landmarker_lite.task');
    final landmarker = await PoseLandmarker.create(
      PoseLandmarkerOptions(
        modelBytes:
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        numPoses: 1,
        runningMode: RunningMode.liveStream,
        delegate: Delegate.cpu,
      ),
    );
    return _RealPoseLandmarkerSession(landmarker);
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
      temporalBufferedFrames: temporalBufferedFrames,
      fitMode: _previewFitMode,
      showFramingGuide: _showFramingGuide,
    );
    predictionListenable.value = GesturePredictionState(
      prediction: prediction,
      islStabilizedLabel: islStabilizedLabel,
      pendingCandidate: pendingCandidate,
      pendingCandidateRecord: pendingCandidateRecord,
      topSignMatches: topSignMatches,
      activeSignModelAvailable: activeSignModelAvailable,
      islModelAvailability: islModelAvailability,
      islModelVersion: islModelVersion,
      confidenceThreshold: confidenceThreshold,
      liveSubtitle: liveSubtitle,
      signingPhase: signingPhase,
    );
    final now = _now();
    if (forceMetrics ||
        now.difference(_lastMetricsUpdate) >=
            const Duration(milliseconds: 500)) {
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
  /// [GestureRecognitionMode.islConversation], [GestureRecognitionMode.isl],
  /// and [GestureRecognitionMode.asl] without leaking camera resources.
  Future<void> setMode(GestureRecognitionMode nextMode) async {
    if (_disposed || _mode == nextMode) return;
    if (cloudConsent ||
        _cloudService != null ||
        _openVocabService != null) {
      cancelCloudInterpretation();
    }
    _mode = nextMode;
    final modeGen = ++_generation;
    _inferenceGeneration++;
    _resetRecognitionTransientState();
    _safeNotifyListeners();

    if (_isSignLanguageMode) {
      await _ensureIslLoaded(modeGen);
    }
  }

  void _resetRecognitionTransientState() {
    _temporalBuffer.reset();
    _multimodalBuffer.reset();
    _signStabilizer.reset();
    _continuousSegmenter.reset();
    _isharaFrames.clear();
    _lastIsharaPrediction = null;
    isharaWords = const [];
    isharaStatus = 'idle';
    _continuousGeneration++;
    _inFlightContinuousTranslate = false;
    _lastPartialTranslateAt = null;
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastBimanualForMotion = null;
    _lastFeedbackLabel = null;
    _lastFeedbackAt = null;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    pendingCandidateRecord = null;
    topSignMatches = const [];
    signingPhase = ContinuousSigningPhase.idle;
    if (isConversationMode) {
      liveSubtitle = _idleOrUnavailableSubtitle();
    } else {
      liveSubtitle = const LiveSubtitleState();
    }
  }

  LiveSubtitleState _idleOrUnavailableSubtitle() {
    if (islEngine == GestureIslEngine.openVocab) {
      return LiveSubtitleState(
        status: SubtitleStatus.idle,
        provenance: TranslationProvenance.cloudInterpretation,
        statusDetail: cloudConsent
            ? 'Online interpretation ready — waiting for visible signing.'
            : 'Online interpretation requires consent in settings.',
      );
    }
    if (_continuousTranslationService.isAvailable) {
      return LiveSubtitleState(
        status: SubtitleStatus.idle,
        provenance: TranslationProvenance.continuousModelTranslation,
        modelVersion: _continuousTranslationService.modelVersion,
      );
    }
    if (experimentalSequenceAssist && _islProtoService.isAvailable) {
      return LiveSubtitleState(
        status: SubtitleStatus.idle,
        provenance: TranslationProvenance.experimentalSignSequence,
        modelVersion: _islProtoService.modelVersion,
        statusDetail:
            'Experimental limited-vocabulary sign sequence active (not full English sentence translation).',
      );
    }
    return LiveSubtitleState(
      status: SubtitleStatus.unavailable,
      provenance: TranslationProvenance.modelUnavailable,
      statusDetail: _continuousTranslationService.errorMessage ??
          'Continuous ISL-to-English sentence model (isl-continuous-translator-v6) is not bundled in this build.',
    );
  }

  Future<void> setIslTaskMode(IslTaskMode nextTaskMode) async {
    if (_disposed || _islTaskMode == nextTaskMode) return;
    _islTaskMode = nextTaskMode;
    final modeGen = ++_generation;
    _inferenceGeneration++;
    _resetRecognitionTransientState();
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
    _resetRecognitionTransientState();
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
    if (isConversationMode) {
      final loadFuture = _continuousTranslationService.load().then((_) async {
        if (!_continuousTranslationService.isAvailable &&
            experimentalSequenceAssist &&
            !_islProtoService.isAvailable) {
          await _islProtoService.load();
        }
      });
      _islLoadInFlight = loadFuture;
      try {
        await loadFuture;
      } finally {
        if (identical(_islLoadInFlight, loadFuture)) {
          _islLoadInFlight = null;
        }
      }
      if (_disposed || expectedGeneration != _generation) return;
      liveSubtitle = _idleOrUnavailableSubtitle();
      _safeNotifyListeners();
      return;
    }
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
    final record = pendingCandidateRecord;
    final candidate = record?.label.trim();
    if (record == null || candidate == null || candidate.isEmpty) return null;
    if (record.sessionGeneration != _generation) {
      pendingCandidateRecord = null;
      _safeNotifyListeners();
      return null;
    }
    final formatted = record.formattedLabel;
    _pushCompositionSnapshot();
    _composedTokens.add(formatted);
    pendingCandidateRecord = null;
    _safeNotifyListeners();
    return formatted;
  }

  /// Appends [pendingCandidateRecord] to composed text and clears it.
  void confirmCandidateSign() {
    _consumePendingCandidate();
  }

  /// Confirms [pendingCandidateRecord] into composed text and immediately speaks
  /// it aloud via [AppVoice.speakNow]. Unstable predictions are never auto-spoken.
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
    pendingCandidateRecord = null;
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
        hearingMicError = 'Speech recognition is not available on this device.';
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

  /// Adds a typed reply from a hearing partner directly into the two-way thread.
  void addTypedPartnerReply(String text) {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _appendBridgeTurn(role: 'speaker', text: trimmed, languageTag: 'TEXT');
    _safeNotifyListeners();
  }

  void editBridgeTurn(int index, String nextText) {
    if (_disposed || index < 0 || index >= _bridgeTurns.length) return;
    final trimmed = nextText.trim();
    if (trimmed.isEmpty) return;
    final current = _bridgeTurns[index];
    _bridgeTurns[index] = BridgeTurn(
      role: current.role,
      text: trimmed,
      timestamp: current.timestamp,
      languageTag: current.languageTag,
    );
    _safeNotifyListeners();
  }

  void deleteBridgeTurn(int index) {
    if (_disposed || index < 0 || index >= _bridgeTurns.length) return;
    _bridgeTurns.removeAt(index);
    _safeNotifyListeners();
  }

  void setShowRawSignTokens(bool value) {
    if (_disposed || showRawSignTokens == value) return;
    showRawSignTokens = value;
    _safeNotifyListeners();
  }

  void setAutoFinalizeUtterances(bool value) {
    if (_disposed || autoFinalizeUtterances == value) return;
    autoFinalizeUtterances = value;
    _safeNotifyListeners();
  }

  void setAutoSpeakConfirmedTranslation(bool value) {
    if (_disposed || autoSpeakConfirmedTranslation == value) return;
    autoSpeakConfirmedTranslation = value;
    if (!value) {
      unawaited(AppVoice.stop());
    }
    _safeNotifyListeners();
  }

  Future<void> setExperimentalSequenceAssist(bool value) async {
    if (_disposed || experimentalSequenceAssist == value) return;
    experimentalSequenceAssist = value;
    if (value && !_islProtoService.isAvailable) {
      await _islProtoService.load();
    }
    if (isConversationMode) {
      liveSubtitle = _idleOrUnavailableSubtitle();
    }
    _safeNotifyListeners();
  }

  void _pushTranscriptUndo() {
    _transcriptUndoStack.add(
      List<ConversationTranscriptEntry>.of(_conversationTranscript),
    );
    while (_transcriptUndoStack.length > _maxCompositionHistory) {
      _transcriptUndoStack.removeAt(0);
    }
  }

  void _appendTranscriptEntry({
    required String englishText,
    required List<String> signTokens,
    required TranslationProvenance provenance,
    bool confirmed = false,
    bool edited = false,
    String? modelVersion,
  }) {
    final trimmed = englishText.trim();
    if (trimmed.isEmpty) return;
    // Prevent consecutive duplicate entries from rapid boundary/confirm events.
    if (_conversationTranscript.isNotEmpty &&
        _conversationTranscript.last.englishText == trimmed &&
        _now().difference(_conversationTranscript.last.timestamp) <
            const Duration(seconds: 2)) {
      return;
    }
    _pushTranscriptUndo();
    _conversationTranscript.add(
      ConversationTranscriptEntry(
        id: '${_now().microsecondsSinceEpoch}_${_conversationTranscript.length}',
        englishText: trimmed,
        signTokens: List<String>.unmodifiable(signTokens),
        timestamp: _now(),
        provenance: provenance,
        confirmed: confirmed,
        edited: edited,
        modelVersion: modelVersion,
      ),
    );
    while (_conversationTranscript.length > _maxTranscriptEntries) {
      _conversationTranscript.removeAt(0);
    }
  }

  /// Manually finishes the active continuous utterance (accessible fallback).
  void finishCurrentUtterance() {
    if (_disposed) return;
    if (islEngine != GestureIslEngine.offline) {
      if (cloudProcessingActive) unawaited(finishCloudUtterance());
      return;
    }
    final hasContinuousBackend = _continuousTranslationService.isAvailable;
    final finalized = _continuousSegmenter.finishUtterance(
      timestampMs: _lastIslTimestamp > 0 ? _lastIslTimestamp : 0,
      requireTokens: !hasContinuousBackend,
    );
    signingPhase = finalized.phase;
    _continuousGeneration++;
    _lastPartialTranslateAt = null;
    if (finalized.didFinalize) {
      _commitFinalizedUtterance(finalized.finalizedTokens);
    } else if (hasContinuousBackend && _multimodalBuffer.hasValidWindow) {
      _commitFinalizedUtterance(const []);
    } else if (liveSubtitle.hasText &&
        liveSubtitle.status == SubtitleStatus.partial) {
      _multimodalBuffer.reset();
      _lastBimanualForMotion = null;
      liveSubtitle = LiveSubtitleState(
        status: SubtitleStatus.finalized,
        provenance: liveSubtitle.provenance,
        englishText: liveSubtitle.englishText,
        signTokens: liveSubtitle.signTokens,
        confidence: liveSubtitle.confidence,
        utteranceId: liveSubtitle.utteranceId,
        modelVersion: liveSubtitle.modelVersion,
      );
      // Draft only: an unverified model result must not enter the confirmed
      // transcript and must not be spoken without explicit signer action.
      if (liveSubtitle.provenance ==
          TranslationProvenance.continuousModelTranslation) {
        liveSubtitle = LiveSubtitleState(
          status: liveSubtitle.status,
          provenance: liveSubtitle.provenance,
          englishText: liveSubtitle.englishText,
          signTokens: liveSubtitle.signTokens,
          confidence: liveSubtitle.confidence,
          utteranceId: liveSubtitle.utteranceId,
          modelVersion: liveSubtitle.modelVersion,
          statusDetail: 'Unverified draft — confirm to add to the transcript.',
        );
      }
    } else {
      _multimodalBuffer.reset();
      _lastBimanualForMotion = null;
    }
    _safeNotifyListeners();
  }

  void _commitFinalizedUtterance(List<String> tokens) {
    final seqFrames = _multimodalBuffer.sequence().frames;
    _multimodalBuffer.reset();
    _lastBimanualForMotion = null;
    _commitFinalizedUtteranceWithFramesSync(seqFrames, tokens);
  }

  void _commitFinalizedUtteranceWithFramesSync(
    List<List<double>> seqFrames,
    List<String> tokens,
  ) {
    if (_continuousTranslationService.isAvailable) {
      final result = _continuousTranslationService.translate(
        sequenceFrames: seqFrames,
        observedTokens: tokens,
        isPartial: false,
        threshold: confidenceThreshold,
      );
      if (_applyFinalizedTranslationResult(result)) return;
    }

    if (experimentalSequenceAssist && tokens.isNotEmpty) {
      final joined = tokens.map(formatSignLabel).join(' · ');
      liveSubtitle = LiveSubtitleState(
        status: SubtitleStatus.finalized,
        provenance: TranslationProvenance.experimentalSignSequence,
        englishText: joined,
        signTokens: tokens,
        confidence: prediction?.confidence ?? 0.0,
        utteranceId: _continuousSegmenter.utteranceId,
        modelVersion: _islProtoService.modelVersion,
        statusDetail:
            'Experimental isolated sign sequence — review or edit into English before speaking.',
      );
      return;
    }

    liveSubtitle = _idleOrUnavailableSubtitle();
  }

  void _commitFinalizedUtteranceAsync(
    List<List<double>> seqFrames,
    List<String> tokens, {
    required int sessionGen,
    required int continuousGen,
  }) {
    unawaited(
      _continuousTranslationService
          .translateAsync(
        sequenceFrames: seqFrames,
        observedTokens: tokens,
        isPartial: false,
        threshold: confidenceThreshold,
      )
          .then((result) {
        if (_disposed ||
            sessionGen != _generation ||
            continuousGen != _continuousGeneration) {
          return;
        }
        if (!_applyFinalizedTranslationResult(result)) {
          liveSubtitle = _idleOrUnavailableSubtitle();
        }
        _safeNotifyListeners();
      }),
    );
  }

  bool _applyFinalizedTranslationResult(ContinuousTranslationResult? result) {
    if (result == null) return false;
    // A model-finalized sentence is a DRAFT, never a confirmed transcript
    // entry and never speakable until the signer explicitly confirms it.
    // This is deliberately independent of [autoSpeakConfirmedTranslation]:
    // no automatic speech of unverified translations is permitted (P0).
    liveSubtitle = LiveSubtitleState(
      status: result.isUncertain
          ? SubtitleStatus.uncertain
          : SubtitleStatus.finalized,
      provenance: TranslationProvenance.continuousModelTranslation,
      englishText: result.englishText,
      signTokens: result.signTokens,
      confidence: result.confidence,
      utteranceId: _continuousSegmenter.utteranceId,
      modelVersion: result.modelVersion,
      statusDetail: result.isUncertain
          ? result.uncertaintyReason
          : 'Unverified draft — confirm to add to the transcript.',
    );
    return true;
  }

  /// Confirms the active subtitle into [conversationTranscript] and bridge thread.
  void confirmCurrentSubtitle({bool speak = false, double rate = 1.0}) {
    if (_disposed) return;
    final sub = liveSubtitle;
    if (!sub.hasText ||
        sub.status == SubtitleStatus.uncertain ||
        sub.status == SubtitleStatus.confirmed) return;
    final provenance = sub.status == SubtitleStatus.userCorrected
        ? TranslationProvenance.userCorrected
        : TranslationProvenance.userConfirmed;
    liveSubtitle = LiveSubtitleState(
      status: SubtitleStatus.confirmed,
      provenance: provenance,
      englishText: sub.englishText,
      signTokens: sub.signTokens,
      confidence: sub.confidence,
      utteranceId: sub.utteranceId,
      modelVersion: sub.modelVersion,
    );
    _appendTranscriptEntry(
      englishText: sub.englishText,
      signTokens: sub.signTokens,
      provenance: provenance,
      confirmed: true,
      edited: sub.status == SubtitleStatus.userCorrected,
      modelVersion: sub.modelVersion,
    );
    recordSignerTurn(sub.englishText);
    _safeNotifyListeners();
    // Speech is gated on explicit signer confirmation, never on model output.
    if (speak || autoSpeakConfirmedTranslation) {
      unawaited(_speakGuardedSubtitle(sub.englishText, rate: rate));
    }
  }

  /// Updates the active subtitle with user-edited English text.
  void editCurrentSubtitle(String editedText) {
    if (_disposed) return;
    final trimmed = editedText.trim();
    if (trimmed.isEmpty) return;
    liveSubtitle = LiveSubtitleState(
      status: SubtitleStatus.userCorrected,
      provenance: TranslationProvenance.userCorrected,
      englishText: trimmed,
      signTokens: liveSubtitle.signTokens,
      // Never fabricate confidence: a user edit is not a model measurement.
      confidence: liveSubtitle.confidence,
      utteranceId: liveSubtitle.utteranceId,
      modelVersion: liveSubtitle.modelVersion,
    );
    _safeNotifyListeners();
  }

  /// Explicit engine selection. Cloud is never enabled implicitly.
  void setIslEngine(GestureIslEngine engine) {
    if (_disposed) return;
    if (engine == islEngine) return;
    if (cloudConsent || _cloudService != null || _openVocabService != null) {
      cancelCloudInterpretation();
    }
    _continuousGeneration++;
    _continuousSegmenter.reset();
    _multimodalBuffer.reset();
    _lastBimanualForMotion = null;
    _lastPartialTranslateAt = null;
    signingPhase = ContinuousSigningPhase.idle;
    islEngine = engine;
    if (engine == GestureIslEngine.offline) {
      cancelCloudInterpretation();
      if (status == GestureMindStatus.running) {
        unawaited(_ensurePoseLandmarker(_lifecycleGeneration));
      }
    } else if (engine == GestureIslEngine.openVocab) {
      cloudStatus = 'open_vocab_ready';
    } else {
      cloudStatus = 'cloud_engine_selected_consent_required';
    }
    if (isConversationMode) liveSubtitle = _idleOrUnavailableSubtitle();
    _safeNotifyListeners();
  }

  void setCloudConsent(bool value) {
    if (_disposed) return;
    cloudConsent = value;
    if (!value) {
      cancelCloudInterpretation();
    } else {
      _continuousGeneration++;
      cloudStatus = 'consent_granted';
    }
    if (isConversationMode && !liveSubtitle.hasText) {
      liveSubtitle = _idleOrUnavailableSubtitle();
    }
    _safeNotifyListeners();
  }

  void setCloudConnection({required String baseUrl, required String token}) {
    if (_disposed) return;
    final nextBaseUrl = baseUrl.trim().isEmpty ? cloudBaseUrl : baseUrl.trim();
    final nextToken = token.trim();
    if (nextBaseUrl == cloudBaseUrl && nextToken == cloudToken) return;
    if (cloudConsent ||
        _cloudService != null ||
        _openVocabService != null) {
      cancelCloudInterpretation();
    }
    cloudBaseUrl = nextBaseUrl;
    // The token is a local development access token, never an OpenAI key.
    cloudToken = nextToken;
    _safeNotifyListeners();
  }

  bool get _openVocabActive =>
      status == GestureMindStatus.running &&
      isConversationMode &&
      islEngine == GestureIslEngine.openVocab;

  /// Signing Activity Detector: hands must be visible and the motion-aware
  /// segmenter must be in an active phase. Idle frames never trigger an API call.
  bool get signingActivityDetected =>
      handCount > 0 &&
      (signingPhase == ContinuousSigningPhase.signingStarted ||
          signingPhase == ContinuousSigningPhase.signingInProgress ||
          signingPhase == ContinuousSigningPhase.partialRecognition);

  bool get cloudProcessingActive =>
      status == GestureMindStatus.running &&
      isConversationMode &&
      islEngine != GestureIslEngine.offline &&
      cloudConsent;

  /// Captures at most one downsampled frame per interval for cloud processing.
  /// Camera rendering is never blocked by this path.
  Future<void> _captureCloudFrame(CameraImage image, int timestampMs) async {
    if (!cloudProcessingActive || _cloudInFlight || _cloudEncoding) return;
    // Open-vocabulary mode uses 4-6 FPS keyframes over a <=3s window.
    if (_openVocabActive && !signingActivityDetected) return;
    final maxFrames =
        _openVocabActive ? _openVocabMaxFrames : 8;
    if (_cloudFrames.length >= maxFrames) return;
    final lastSample = _lastCloudSampleMs;
    final minInterval =
        _openVocabActive ? _openVocabSampleIntervalMs : 220;
    if (lastSample != null && timestampMs - lastSample < minInterval) return;
    _lastCloudSampleMs = timestampMs;
    final generation = _cloudGeneration;
    _cloudEncoding = true;
    try {
      final encoded =
          await (_cloudFrameEncoder?.call(image) ?? _encodeCloudFrame(image));
      if (encoded == null ||
          generation != _cloudGeneration ||
          !cloudProcessingActive ||
          _cloudInFlight) {
        return;
      }
      _cloudFrames.add((timestampMs: timestampMs, bytes: encoded));
    } catch (_) {
      // A frame that cannot be encoded is dropped; never invent a translation.
    } finally {
      if (generation == _cloudGeneration) _cloudEncoding = false;
    }
  }

  Future<Uint8List?> _encodeCloudFrame(CameraImage image) async {
    late final Uint8List rgb;
    late final int width;
    late final int height;
    if (image.format.group == ImageFormatGroup.yuv420 &&
        image.planes.length == 3) {
      final converted = yuv420ToRgb(
        width: image.width,
        height: image.height,
        y: image.planes[0].bytes,
        u: image.planes[1].bytes,
        v: image.planes[2].bytes,
        yRowStride: image.planes[0].bytesPerRow,
        uvRowStride: image.planes[1].bytesPerRow,
        vRowStride: image.planes[2].bytesPerRow,
        yPixelStride: image.planes[0].bytesPerPixel ?? 1,
        uvPixelStride: image.planes[1].bytesPerPixel ?? 1,
        vPixelStride: image.planes[2].bytesPerPixel ?? 1,
        maxDimension: 384,
      );
      rgb = converted.bytes;
      width = converted.width;
      height = converted.height;
    } else if (image.format.group == ImageFormatGroup.bgra8888 &&
        image.planes.isNotEmpty) {
      rgb = image.planes.first.bytes;
      width = image.width;
      height = image.height;
    } else {
      return null;
    }
    final rgba = Uint8List(width * height * 4);
    final hasAlpha = rgb.length >= width * height * 4;
    for (var p = 0; p < width * height; p++) {
      if (hasAlpha) {
        rgba[p * 4] = rgb[p * 4 + 2];
        rgba[p * 4 + 1] = rgb[p * 4 + 1];
        rgba[p * 4 + 2] = rgb[p * 4];
        rgba[p * 4 + 3] = 255;
      } else {
        rgba[p * 4] = rgb[p * 3];
        rgba[p * 4 + 1] = rgb[p * 3 + 1];
        rgba[p * 4 + 2] = rgb[p * 3 + 2];
        rgba[p * 4 + 3] = 255;
      }
    }
    final decoded = ui.decodeImageFromPixelsSync(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
    );
    final encoded = await decoded.toByteData(format: ui.ImageByteFormat.png);
    decoded.dispose();
    return encoded?.buffer
        .asUint8List(encoded.offsetInBytes, encoded.lengthInBytes);
  }

  void _maybeAutoTranslateCloud(int timestampMs) {
    if (!cloudProcessingActive || _cloudInFlight) return;
    if (_openVocabActive && !signingActivityDetected) return;
    if (_cloudFrames.length < 4) return;
    final lastRequest = _lastCloudRequestMs;
    final interval =
        _openVocabActive ? _openVocabRequestIntervalMs : _cloudRequestIntervalMs;
    if (lastRequest != null && timestampMs - lastRequest < interval) return;
    unawaited(_finishCloudUtterance(timestampMs));
  }

  /// Sends the ordered temporal window to the authenticated backend.
  /// Results are drafts only and require signer confirmation.
  Future<bool> finishCloudUtterance() => _finishCloudUtterance(_cloudNowMs);

  /// Continuity context for the VLM: only user-confirmed sentences.
  List<String> _confirmedEnglishContext() {
    final lines = _conversationTranscript
        .where((entry) => entry.confirmed && entry.englishText.trim().isNotEmpty)
        .map((entry) => entry.englishText.trim())
        .toList();
    return lines.length > 2 ? lines.sublist(lines.length - 2) : lines;
  }

  Future<bool> _finishCloudUtterance(int timestampMs) async {
    if (_disposed || !cloudProcessingActive || _cloudInFlight) return false;
    if (_cloudFrames.isEmpty) return false;
    final frames =
        List<({int timestampMs, Uint8List bytes})>.from(_cloudFrames);
    _cloudFrames.clear();
    _cloudInFlight = true;
    _lastCloudRequestMs = timestampMs;
    final generation = _cloudGeneration;
    try {
      if (_openVocabActive) {
        translating = true;
        _safeNotifyListeners();
        final service = _openVocabService ??=
            _openVocabServiceFactory?.call(cloudBaseUrl, cloudToken) ??
                OpenVocabIslService(baseUrl: cloudBaseUrl, token: cloudToken);
        final context = _confirmedEnglishContext();
        final result = await service.translate(
          frames: [for (final frame in frames) frame.bytes],
          timestampsMs: [for (final frame in frames) frame.timestampMs],
          previousEnglish: context,
        );
        if (_disposed ||
            generation != _cloudGeneration ||
            !cloudProcessingActive) {
          return false;
        }
        lastOpenVocabResult = result;
        cloudStatus = result.status;
        final accepted = result.canUpdateDraft(context);
        liveSubtitle = LiveSubtitleState(
          status: accepted ? SubtitleStatus.partial : SubtitleStatus.uncertain,
          provenance: TranslationProvenance.cloudInterpretation,
          englishText: accepted
              ? result.english.trim()
              : TranslationSanityGuard.unsupportedSigningMessage,
          signTokens: accepted ? result.glosses : const <String>[],
          confidence: result.confidence,
          utteranceId: _continuousSegmenter.utteranceId,
          modelVersion: '${result.model}/${result.promptVersion}',
          statusDetail: accepted
              ? 'Open-vocabulary AI draft — review before confirming.'
              : result.reason.isEmpty
                  ? 'No clear ISL signing in this window.'
                  : 'Draft withheld (${result.reason}).',
        );
        return accepted;
      }
      final service = _cloudService ??=
          _cloudServiceFactory?.call(cloudBaseUrl, cloudToken) ??
              CloudIslService(baseUrl: cloudBaseUrl, token: cloudToken);
      final result = await service.translate(
        frames: [for (final frame in frames) frame.bytes],
        timestampsMs: [for (final frame in frames) frame.timestampMs],
        consent: cloudConsent,
      );
      if (_disposed || generation != _cloudGeneration || !cloudProcessingActive)
        return false;
      cloudStatus = result.status;
      final status = switch (result.status) {
        'translation_draft' => SubtitleStatus.finalized,
        'partial' => SubtitleStatus.partial,
        _ => SubtitleStatus.uncertain,
      };
      liveSubtitle = LiveSubtitleState(
        status: status,
        provenance: TranslationProvenance.cloudInterpretation,
        englishText: status == SubtitleStatus.uncertain
            ? TranslationSanityGuard.unsupportedSigningMessage
            : result.englishTranslation,
        signTokens: result.recognizedSigns,
        confidence: 0.0,
        utteranceId: _continuousSegmenter.utteranceId,
        modelVersion: '${result.model}/${result.promptVersion}',
        statusDetail: result.clarificationMessage.isNotEmpty
            ? result.clarificationMessage
            : 'Experimental cloud interpretation — review before confirming.',
      );
      return true;
    } on OpenVocabIslException catch (error) {
      // Surface the actual provider/configuration failure instead of a
      // misleading "invalid_response" placeholder.
      if (!_disposed && generation == _cloudGeneration && cloudProcessingActive) {
        cloudStatus = error.code;
        liveSubtitle = LiveSubtitleState(
          status: SubtitleStatus.uncertain,
          provenance: TranslationProvenance.cloudInterpretation,
          englishText: TranslationSanityGuard.unsupportedSigningMessage,
          confidence: 0.0,
          modelVersion: error.code,
          statusDetail: 'Open-vocabulary translation unavailable: ${error.code}',
        );
      }
      return false;
    } on CloudIslException catch (error) {
      if (!_disposed &&
          generation == _cloudGeneration &&
          cloudProcessingActive) {
        cloudStatus = error.code;
        liveSubtitle = LiveSubtitleState(
          status: SubtitleStatus.uncertain,
          provenance: TranslationProvenance.cloudInterpretation,
          englishText: TranslationSanityGuard.unsupportedSigningMessage,
          confidence: 0.0,
          modelVersion: cloudStatus,
          statusDetail: 'Cloud interpretation unavailable: ${error.code}',
        );
      }
      return false;
    } catch (_) {
      if (!_disposed &&
          generation == _cloudGeneration &&
          cloudProcessingActive) {
        cloudStatus = 'invalid_response';
        liveSubtitle = const LiveSubtitleState(
          status: SubtitleStatus.uncertain,
          provenance: TranslationProvenance.cloudInterpretation,
          englishText: TranslationSanityGuard.unsupportedSigningMessage,
          statusDetail: 'Cloud interpretation unavailable: invalid response.',
        );
      }
      return false;
    } finally {
      if (generation == _cloudGeneration) {
        _lastCloudRequestMs = _cloudNowMs;
        _cloudInFlight = false;
        translating = false;
        if (!_disposed) _safeNotifyListeners();
      }
    }
  }

  void cancelCloudInterpretation() {
    cloudConsent = false;
    _cloudGeneration++;
    final service = _cloudService;
    final openVocabService = _openVocabService;
    _cloudService = null;
    _openVocabService = null;
    if (service != null) unawaited(service.cancel().catchError((Object _) {}));
    openVocabService?.reset();
    _cloudFrames.clear();
    _cloudInFlight = false;
    _cloudEncoding = false;
    translating = false;
    _lastCloudSampleMs = null;
    _lastCloudRequestMs = null;
    cloudStatus = 'stopped';
    _safeNotifyListeners();
  }

  void repeatCurrentSigning() {
    if (_disposed) return;
    _continuousSegmenter.reset();
    _multimodalBuffer.reset();
    _temporalBuffer.reset();
    _signStabilizer.reset();
    signingPhase = ContinuousSigningPhase.idle;
    liveSubtitle = _idleOrUnavailableSubtitle();
    _safeNotifyListeners();
  }

  void undoLastTranscriptEntry() {
    if (_disposed || _transcriptUndoStack.isEmpty) return;
    final prev = _transcriptUndoStack.removeLast();
    _conversationTranscript
      ..clear()
      ..addAll(prev);
    _safeNotifyListeners();
  }

  void editTranscriptEntry(String id, String nextText) {
    if (_disposed) return;
    final trimmed = nextText.trim();
    if (trimmed.isEmpty) return;
    final idx = _conversationTranscript.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    _pushTranscriptUndo();
    _conversationTranscript[idx] = _conversationTranscript[idx].copyWith(
      englishText: trimmed,
      edited: true,
      confirmed: true,
      provenance: TranslationProvenance.userCorrected,
    );
    _safeNotifyListeners();
  }

  void deleteTranscriptEntry(String id) {
    if (_disposed) return;
    final exists = _conversationTranscript.any((e) => e.id == id);
    if (!exists) return;
    _pushTranscriptUndo();
    _conversationTranscript.removeWhere((e) => e.id == id);
    _safeNotifyListeners();
  }

  void clearConversationTranscript() {
    if (_disposed) return;
    if (_conversationTranscript.isEmpty && !liveSubtitle.hasText) return;
    if (_conversationTranscript.isNotEmpty) {
      _pushTranscriptUndo();
      _conversationTranscript.clear();
    }
    repeatCurrentSigning();
  }

  Future<bool> _speakGuardedSubtitle(String text, {double rate = 1.0}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty ||
        trimmed == TranslationSanityGuard.uncertainFallbackMessage ||
        trimmed == TranslationSanityGuard.waitingForSigningMessage ||
        trimmed == TranslationSanityGuard.partialRecognitionMessage ||
        trimmed == TranslationSanityGuard.unsupportedSigningMessage) {
      return false;
    }
    final now = _now();
    if (_lastSpokenSubtitleKey == trimmed &&
        _lastSpokenSubtitleAt != null &&
        now.difference(_lastSpokenSubtitleAt!) < _feedbackCooldown) {
      return false;
    }
    _lastSpokenSubtitleKey = trimmed;
    _lastSpokenSubtitleAt = now;
    await AppVoice.speakNow(trimmed, rate: rate);
    return true;
  }

  Future<bool> speakCurrentOrConfirmedTranslation({double rate = 1.0}) async {
    if (_disposed) return false;
    if (liveSubtitle.isSpeakable) {
      return _speakGuardedSubtitle(liveSubtitle.englishText, rate: rate);
    }
    // Do not speak an older message while a newer, unconfirmed draft is shown.
    if (liveSubtitle.hasText) return false;
    // Only user-confirmed/edited entries may be spoken from history.
    // An unverified continuous-model draft is never spoken implicitly.
    for (final entry in _conversationTranscript.reversed) {
      if (entry.confirmed) {
        return _speakGuardedSubtitle(entry.englishText, rate: rate);
      }
    }
    return false;
  }

  Future<bool> speakFullConversationTranscript({double rate = 1.0}) async {
    if (_disposed || _conversationTranscript.isEmpty) return false;
    final joined = _conversationTranscript
        .where((e) => e.confirmed)
        .map((e) => e.englishText.trim())
        .where((e) => e.isNotEmpty)
        .join('. ');
    if (joined.isEmpty) return false;
    await AppVoice.speakNow(joined, rate: rate);
    return true;
  }

  @visibleForTesting
  void processConversationInferenceForTest({
    required List<HandObservation> hands,
    UpperBodyPoseObservation? pose,
    required int timestampMs,
    List<String> observedTokens = const [],
    int rotationDegrees = 0,
  }) {
    final res = _multimodalExtractor.extract(
      hands,
      pose: pose,
      rotationDegrees: rotationDegrees,
      previousBimanualFeatures: _lastBimanualForMotion,
    );
    if (res == null) return;
    _lastBimanualForMotion =
        res.features.sublist(0, BimanualFeatureExtractor.featureDim);
    _multimodalBuffer.push(
      features: res.features,
      timestampMs: timestampMs,
      hasHands: res.hasAnyHand,
    );
    _processConversationSegment(
      timestampMs: timestampMs,
      hasHands: res.hasAnyHand,
      motionEnergy: res.motionEnergy,
      observedToken: observedTokens.isNotEmpty ? observedTokens.last : null,
      allowAsyncWorker: false,
    );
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

  /// Dismisses [pendingCandidateRecord] without appending it.
  void dismissCandidateSign() {
    if (_disposed || pendingCandidateRecord == null) return;
    pendingCandidateRecord = null;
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
    if (_composedTokens.isEmpty && pendingCandidateRecord == null) return;
    if (_composedTokens.isNotEmpty) {
      _pushCompositionSnapshot();
      _composedTokens.clear();
    }
    pendingCandidateRecord = null;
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
    final source = await rootBundle
        .loadString('assets/models/hagridv2-singlehand-mlp-v1.json');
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

  /// Opens PoseLandmarker only when the offline holistic features need it, or
  /// when a test injected a fake factory. Failures degrade to `poseValid = 0`.
  Future<void> _ensurePoseLandmarker(int lifecycleGen) async {
    if (_poseLandmarker != null) return;
    if (!_poseFactoryProvided && islEngine != GestureIslEngine.offline) return;
    try {
      final pose = await _poseLandmarkerFactory();
      if (_disposed || lifecycleGen != _lifecycleGeneration) {
        await pose.dispose();
        return;
      }
      _poseLandmarker = pose;
      _poseResults = pose.results.listen(
        _onPoseResult,
        onError: (Object _) {
          _poseAvailable = false;
        },
      );
    } catch (_) {
      _poseAvailable = false;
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
    _multimodalBuffer.reset();
    _signStabilizer.reset();
    _continuousSegmenter.reset();
    _lastIslTimestamp = -1;
    _lastFeatures = null;
    _lastBimanualForMotion = null;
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
    pendingCandidateRecord = null;
    topSignMatches = const [];
    signingPhase = ContinuousSigningPhase.idle;
    liveSubtitle = isConversationMode
        ? _idleOrUnavailableSubtitle()
        : const LiveSubtitleState();
    frameSize = null;
    frameRotation = 0;
    frameMirrored = false;
    _safeNotifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      status = GestureMindStatus.unsupported;
      errorMessage =
          'GestureMind live recognition is only verified on Android in this build.';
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
      _cameraIndex = cameras
          .indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (_cameraIndex < 0) _cameraIndex = 0;
      final selected = cameras[_cameraIndex];

      // Preload the active mode's model in parallel with camera initialization
      // and HandLandmarker creation so first-hand inference has no extra latency.
      final modelFuture = (_isSignLanguageMode
              ? (isConversationMode
                  ? _continuousTranslationService.load().then((_) async {
                      if (!_continuousTranslationService.isAvailable &&
                          experimentalSequenceAssist &&
                          !_islProtoService.isAvailable) {
                        await _islProtoService.load();
                      }
                    })
                  : _isPrototypeModeActive
                      ? (_activeProtoService?.load().then((_) {}) ??
                          Future<void>.value())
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
      _results =
          _landmarker!.results.listen(_onResult, onError: _onResultError);

      // Pose is needed by the offline holistic (115-dim) layout only. Skipping
      // it in open-vocab mode also avoids loading a native task in unit tests.
      await _ensurePoseLandmarker(lifecycleGen);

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
      if (isConversationMode &&
          liveSubtitle.status != SubtitleStatus.finalized &&
          liveSubtitle.status != SubtitleStatus.userCorrected &&
          liveSubtitle.status != SubtitleStatus.confirmed) {
        liveSubtitle = _idleOrUnavailableSubtitle();
      }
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
    final isFront =
        camera.description.lensDirection == CameraLensDirection.front;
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
      unawaited(_captureCloudFrame(image, timestamp));
      _maybeAutoTranslateCloud(timestamp);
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
      if (_isSignLanguageMode && _poseLandmarker != null) {
        _poseLandmarker!.detectAsync(
          visionImage,
          timestampMilliseconds: timestamp,
          rotationDegrees: rotation,
        );
      }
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

  void _onPoseResult(PoseLandmarkerResult result) {
    if (_disposed || status != GestureMindStatus.running) return;
    final pose = result.poseLandmarks;
    if (pose.isEmpty || pose.first.length < 25) {
      _latestPose = null;
      _poseAvailable = false;
      return;
    }
    final landmarks = pose.first;
    final poseFrame = Float32List(33 * 4);
    for (var i = 0; i < landmarks.length && i < 33; i++) {
      final point = landmarks[i];
      poseFrame[i * 4] = point.x;
      poseFrame[i * 4 + 1] = point.y;
      poseFrame[i * 4 + 2] = point.z;
      poseFrame[i * 4 + 3] = point.visibility ?? 0.0;
    }
    _latestPoseFrame = poseFrame;
    final visibility = [for (final point in landmarks) point.visibility ?? 0.0];
    // The 115-dim extractor requires nose + both shoulders to be visible.
    final usable = visibility[0] >= 0.25 &&
        visibility[11] >= 0.25 &&
        visibility[12] >= 0.25;
    _latestPose = usable
        ? UpperBodyPoseObservation.fromMediaPipe33(
            [for (final point in landmarks) Offset(point.x, point.y)],
            visibility: visibility,
          )
        : null;
    _poseAvailable = _latestPose != null;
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
    signingDetected = handCount > 0;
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

  /// Captures one synchronous landmark frame for the on-device Ishara model.
  /// Hand slotting mirrors Ishara's browser port: MediaPipe "Left" is the
  /// signer's right hand, so it goes in slot 1.
  void _recordIsharaFrame(HandLandmarkerResult result) {
    if (!isharaEnabled ||
        _poseLandmarker == null ||
        _latestPoseFrame == null ||
        status != GestureMindStatus.running) {
      return;
    }
    final pose = _latestPoseFrame!;
    final left = Float32List(21 * 3);
    final right = Float32List(21 * 3);
    final mask = Float32List(2);
    for (var i = 0; i < result.handLandmarks.length && i < 2; i++) {
      final landmarks = result.handLandmarks[i];
      if (landmarks.length < 21) continue;
      final label = result.handedness[i].isEmpty
          ? ''
          : (result.handedness[i].first.categoryName ?? '').toLowerCase();
      final hand = label == 'left' ? right : left;
      final slot = label == 'left' ? 1 : 0;
      for (var j = 0; j < 21; j++) {
        hand[j * 3] = landmarks[j].x;
        hand[j * 3 + 1] = landmarks[j].y;
        hand[j * 3 + 2] = landmarks[j].z;
      }
      mask[slot] = 1.0;
    }
    _isharaFrames.add(
      IsharaFrame(
        pose: Float32List.fromList(pose),
        left: left,
        right: right,
        mask: mask,
      ),
    );
    if (_isharaFrames.length > 96) _isharaFrames.removeAt(0);
    final now = DateTime.now();
    if (_isharaFrames.length >= 40 &&
        (_lastIsharaPrediction == null ||
            now.difference(_lastIsharaPrediction!) >= const Duration(seconds: 1))) {
      unawaited(_runIsharaPrediction());
    }
  }

  Future<void> _runIsharaPrediction() async {
    if (isharaBusy || _isharaFrames.isEmpty) return;
    isharaBusy = true;
    isharaStatus = 'recognizing';
    _safeNotifyListeners();
    final frames = List<IsharaFrame>.from(_isharaFrames);
    final aspect =
        (frameSize?.width ?? 640) / (frameSize?.height ?? 480);
    try {
      isharaWords = await _isharaWordService.predict(frames, aspect: aspect);
      isharaStatus = isharaWords.isEmpty ? 'unavailable' : 'ready';
    } catch (_) {
      isharaStatus = 'error';
    } finally {
      _lastIsharaPrediction = DateTime.now();
      isharaBusy = false;
      if (!_disposed) _safeNotifyListeners();
    }
  }

  Future<void> recognizeIsharaWord() => _runIsharaPrediction();

  /// Explicitly adds an Ishara word prediction to the confirmed transcript.
  /// An isolated word is never auto-spoken or auto-finalized.
  void addIsharaWordToTranscript(IsharaWordPrediction word) {
    if (_disposed || word.confidence < 0.3 || word.word.trim().isEmpty) return;
    _appendTranscriptEntry(
      englishText: word.word,
      signTokens: [word.word.toUpperCase()],
      provenance: TranslationProvenance.userConfirmed,
      confirmed: true,
      modelVersion: 'ishara-315-words',
    );
    recordSignerTurn(word.word);
    _safeNotifyListeners();
  }

  void setIsharaEnabled(bool value) {
    if (_disposed) return;
    isharaEnabled = value;
    if (!value) {
      _isharaFrames.clear();
      isharaWords = const [];
      isharaStatus = 'idle';
    }
    _safeNotifyListeners();
  }

  void _onIslResult(
    HandLandmarkerResult result, {
    required int? ts,
    required int rotation,
  }) {
    final hands = result.handLandmarks;
    _recordIsharaFrame(result);
    final observations = HandObservation.fromResult(result);
    final bimanual = _bimanualExtractor.extract(
      observations,
      rotationDegrees: rotation,
    );

    if (observations.isNotEmpty && bimanual == null) {
      _inferenceGeneration++;
      _lastFeatures = null;
      handCount = hands.length;
      signingDetected = handCount > 0;
      prediction = null;
      overlayLandmarks = null;
      overlayHands = const [];
      islStabilizedLabel = null;
      pendingCandidateRecord = null;
      topSignMatches = const [];
      rejectedFrames++;
      _notifyThrottled();
      return;
    }

    final validHands = hands.take(2).toList(growable: false);
    handCount = hands.length;
    signingDetected = handCount > 0;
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

    if (isConversationMode) {
      _onConversationResult(
        observations: observations,
        bimanual: bimanual,
        islTs: islTs,
        rotation: rotation,
      );
      return;
    }

    if (!activeSignModelAvailable) {
      if (islModelAvailability == IslModelAvailability.unknown) {
        unawaited(_ensureIslLoaded(_generation));
      }
      // Never substitute HaGRIDv2 generic gesture outputs for ISL or ASL.
      prediction = null;
      islStabilizedLabel = null;
      pendingCandidateRecord = null;
      topSignMatches = const [];
      _notifyThrottled();
      return;
    }

    if (!(bimanual?.hasAnyHand ?? false)) {
      final stabilized = _signStabilizer.observe(label: null);
      prediction = null;
      islStabilizedLabel = stabilized.confirmedLabel;
      if (stabilized.confirmedLabel == null) {
        pendingCandidateRecord = null;
      }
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
    if (stabilized.confirmedLabel == null) {
      // Keep displayed label and confirmation candidate synchronized.
      pendingCandidateRecord = null;
    } else if (stabilized.newlyConfirmed) {
      pendingCandidateRecord = SignCandidate(
        id: ++_candidateSequence,
        label: stabilized.confirmedLabel!,
        formattedLabel: formatSignLabel(stabilized.confirmedLabel!),
        confidence: stabilized.averageConfidence > 0
            ? stabilized.averageConfidence
            : (rawPrediction?.confidence ?? confidenceThreshold),
        timestampMs: islTs,
        modeName: _mode.name,
        taskModeName: _mode == GestureRecognitionMode.asl
            ? _aslTaskMode.name
            : _islTaskMode.name,
        sessionGeneration: _generation,
      );
      AppFeedback.light();
    }
    // Never auto-speak unstable sign predictions; user speaks or confirms on demand.
    _notifyThrottled();
  }

  void _onConversationResult({
    required List<HandObservation> observations,
    required BimanualFrameResult? bimanual,
    required int islTs,
    required int rotation,
  }) {
    final mm = _multimodalExtractor.extract(
      observations,
      pose: _latestPose,
      rotationDegrees: rotation,
      previousBimanualFeatures: _lastBimanualForMotion,
    );
    if (mm != null) {
      _lastBimanualForMotion =
          mm.features.sublist(0, BimanualFeatureExtractor.featureDim);
      _multimodalBuffer.push(
        features: mm.features,
        timestampMs: islTs,
        hasHands: mm.hasAnyHand,
      );
    }
    final hasHands = bimanual?.hasAnyHand ?? false;
    final motionEnergy = mm?.motionEnergy ?? 0.0;

    if (!_continuousTranslationService.isAvailable) {
      if (_continuousTranslationService.availability ==
          IslModelAvailability.unknown) {
        unawaited(_ensureIslLoaded(_generation));
      }
      String? experimentalToken;
      if (experimentalSequenceAssist &&
          hasHands &&
          _islProtoService.isAvailable) {
        final protoPred = _islProtoService.classify(
          _temporalBuffer.sequence(),
          topK: 3,
          threshold: confidenceThreshold,
        );
        topSignMatches = protoPred?.matches ?? const [];
        final rawPred = _predictionFromPrototype(protoPred);
        prediction = rawPred;
        final stabilized = _signStabilizer.observePrediction(rawPred);
        if (stabilized.newlyConfirmed && stabilized.confirmedLabel != null) {
          experimentalToken = stabilized.confirmedLabel;
        }
      } else {
        topSignMatches = const [];
        prediction = null;
      }

      _processConversationSegment(
        timestampMs: islTs,
        hasHands: hasHands,
        motionEnergy: motionEnergy,
        observedToken: experimentalToken,
        allowAsyncWorker: true,
      );
      _notifyThrottled();
      return;
    }

    _processConversationSegment(
      timestampMs: islTs,
      hasHands: hasHands,
      motionEnergy: motionEnergy,
      observedToken: null,
      allowAsyncWorker: true,
    );
    _notifyThrottled();
  }

  void _processConversationSegment({
    required int timestampMs,
    required bool hasHands,
    required double motionEnergy,
    String? observedToken,
    bool allowAsyncWorker = false,
  }) {
    final continuousAvailable = _continuousTranslationService.isAvailable;
    final seg = _continuousSegmenter.observeFrame(
      timestampMs: timestampMs,
      hasHands: hasHands,
      motionEnergy: motionEnergy,
      token: observedToken,
      sequenceMode: continuousAvailable,
    );
    signingPhase = seg.phase;

    // Online modes must never replace an AI draft with a forced closed-set
    // prediction from the offline model.
    if (islEngine != GestureIslEngine.offline) return;

    if (seg.didFinalize) {
      if (autoFinalizeUtterances) {
        final seqFrames = _multimodalBuffer.sequence().frames;
        _multimodalBuffer.reset();
        _lastBimanualForMotion = null;
        _lastPartialTranslateAt = null;
        final contGen = ++_continuousGeneration;
        if (allowAsyncWorker &&
            _continuousTranslationService.usesNeuralBackend) {
          _commitFinalizedUtteranceAsync(
            seqFrames,
            seg.finalizedTokens,
            sessionGen: _generation,
            continuousGen: contGen,
          );
        } else {
          _commitFinalizedUtteranceWithFramesSync(
              seqFrames, seg.finalizedTokens);
        }
      }
      return;
    }

    if (!continuousAvailable) {
      if (experimentalSequenceAssist && seg.activeTokens.isNotEmpty) {
        final joined = seg.activeTokens.map(formatSignLabel).join(' · ');
        liveSubtitle = LiveSubtitleState(
          status: SubtitleStatus.partial,
          provenance: TranslationProvenance.experimentalSignSequence,
          englishText: joined,
          signTokens: seg.activeTokens,
          confidence: prediction?.confidence ?? 0.0,
          utteranceId: seg.utteranceId,
          modelVersion: _islProtoService.modelVersion,
          statusDetail:
              'Experimental sign sequence only — not continuous English translation.',
        );
      } else if (liveSubtitle.status != SubtitleStatus.finalized &&
          liveSubtitle.status != SubtitleStatus.userCorrected &&
          liveSubtitle.status != SubtitleStatus.confirmed) {
        liveSubtitle = _idleOrUnavailableSubtitle();
      }
      return;
    }

    if (!hasHands && seg.phase == ContinuousSigningPhase.idle) {
      _multimodalBuffer.reset();
      _lastBimanualForMotion = null;
      _lastPartialTranslateAt = null;
      if (liveSubtitle.status == SubtitleStatus.partial) {
        liveSubtitle = _idleOrUnavailableSubtitle();
      }
      return;
    }

    final seq = _multimodalBuffer.sequence();
    final minValidFrames =
        _continuousTranslationService.usesNeuralBackend ? 4 : 1;
    if (seq.validFrameCount < minValidFrames) {
      return;
    }

    if (allowAsyncWorker && _continuousTranslationService.usesNeuralBackend) {
      final now = _now();
      if (_inFlightContinuousTranslate ||
          (_lastPartialTranslateAt != null &&
              now.difference(_lastPartialTranslateAt!) <
                  _livePartialTranslateInterval)) {
        return;
      }
      _inFlightContinuousTranslate = true;
      _lastPartialTranslateAt = now;
      final sessionGen = _generation;
      final contGen = _continuousGeneration;
      final utteranceId = seg.utteranceId;
      unawaited(
        _continuousTranslationService
            .translateAsync(
          sequenceFrames: seq.frames,
          observedTokens: seg.activeTokens,
          isPartial: true,
          threshold: confidenceThreshold,
        )
            .then((res) {
          if (_disposed ||
              sessionGen != _generation ||
              contGen != _continuousGeneration ||
              signingPhase == ContinuousSigningPhase.finalizedUtterance) {
            return;
          }
          if (res != null) {
            liveSubtitle = LiveSubtitleState(
              status: res.isUncertain
                  ? SubtitleStatus.uncertain
                  : SubtitleStatus.partial,
              provenance: TranslationProvenance.continuousModelTranslation,
              englishText: res.englishText,
              signTokens: res.signTokens,
              confidence: res.confidence,
              utteranceId: utteranceId,
              modelVersion: res.modelVersion,
              statusDetail: res.uncertaintyReason,
            );
            _notifyThrottled();
          }
        }).whenComplete(() {
          _inFlightContinuousTranslate = false;
        }),
      );
      return;
    }

    final res = _continuousTranslationService.translate(
      sequenceFrames: seq.frames,
      observedTokens: seg.activeTokens,
      isPartial: true,
      threshold: confidenceThreshold,
    );
    if (res != null) {
      liveSubtitle = LiveSubtitleState(
        status:
            res.isUncertain ? SubtitleStatus.uncertain : SubtitleStatus.partial,
        provenance: TranslationProvenance.continuousModelTranslation,
        englishText: res.englishText,
        signTokens: res.signTokens,
        confidence: res.confidence,
        utteranceId: seg.utteranceId,
        modelVersion: res.modelVersion,
        statusDetail: res.uncertaintyReason,
      );
    }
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
    _multimodalBuffer.reset();
    _signStabilizer.reset();
    _continuousSegmenter.reset();
    _lastIslTimestamp = -1;
    _frameMetadata.clear();
    _lastFeatures = null;
    _lastBimanualForMotion = null;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    overlayHands = const [];
    islStabilizedLabel = null;
    pendingCandidateRecord = null;
    topSignMatches = const [];
    signingPhase = ContinuousSigningPhase.idle;
    liveSubtitle = isConversationMode
        ? _idleOrUnavailableSubtitle()
        : const LiveSubtitleState();
    status = GestureMindStatus.error;
    errorCode = 'detector';
    errorMessage = 'Hand detection failed: $error';
    _safeNotifyListeners();
    unawaited(_releaseResources());
  }

  /// Switches between the front and back cameras while inference continues.
  Future<void> switchCamera() async {
    if (_disposed || !canSwitchCamera || status != GestureMindStatus.running)
      return;
    if (cloudConsent ||
        _cloudService != null ||
        _openVocabService != null) {
      cancelCloudInterpretation();
    }
    final lifecycleGen = ++_lifecycleGeneration;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: true);
    _resetRecognitionTransientState();
    _frameMetadata.clear();
    frameRotation = 0;
    frameMirrored = false;
    frameSize = null;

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
      if (isConversationMode) {
        final seq = _multimodalBuffer.sequence();
        if (islEngine == GestureIslEngine.offline &&
            _continuousTranslationService.isAvailable &&
            seq.validFrameCount >= 4) {
          final isPartial = liveSubtitle.status == SubtitleStatus.partial ||
              signingPhase != ContinuousSigningPhase.finalizedUtterance;
          final res = _continuousTranslationService.translate(
            sequenceFrames: seq.frames,
            observedTokens: _continuousSegmenter.activeTokens,
            isPartial: isPartial,
            threshold: confidenceThreshold,
          );
          if (res != null) {
            liveSubtitle = LiveSubtitleState(
              status: res.isUncertain
                  ? SubtitleStatus.uncertain
                  : (isPartial
                      ? SubtitleStatus.partial
                      : SubtitleStatus.finalized),
              provenance: TranslationProvenance.continuousModelTranslation,
              englishText: res.englishText,
              signTokens: res.signTokens,
              confidence: res.confidence,
              utteranceId: _continuousSegmenter.utteranceId,
              modelVersion: res.modelVersion,
              statusDetail: res.uncertaintyReason,
            );
          }
        }
      } else if (_isPrototypeModeActive) {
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
    if (cloudConsent ||
        _cloudService != null ||
        _openVocabService != null) {
      cancelCloudInterpretation();
    }
    status = GestureMindStatus.stopping;
    _lifecycleGeneration++;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: true);
    _resetRecognitionTransientState();
    _frameMetadata.clear();
    _safeNotifyListeners();
    await _releaseResources();
    _reusableRgbBuffer = null;
    unawaited(AppVoice.stop());
    if (_disposed) return;
    status = GestureMindStatus.idle;
    _resetRecognitionTransientState();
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
    await _poseResults?.cancel();
    _poseResults = null;
    final poseLandmarker = _poseLandmarker;
    _poseLandmarker = null;
    _latestPose = null;
    _poseAvailable = false;
    try {
      await poseLandmarker?.dispose();
    } catch (_) {
      // Pose task is optional; a failed open must not block shutdown.
    }
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      unawaited(AppVoice.stop());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // Never keep a camera stream or MediaPipe task alive in the background.
      // The user must explicitly start assistance again on return.
      if (status == GestureMindStatus.running ||
          status == GestureMindStatus.starting) {
        unawaited(stop());
      }
    }
  }

  @override
  void dispose() {
    if (cloudConsent ||
        _cloudService != null ||
        _openVocabService != null) {
      cancelCloudInterpretation();
    }
    _disposed = true;
    _lifecycleGeneration++;
    _generation++;
    _inferenceGeneration++;
    _scheduler.resetSession(preserveInitTimings: false);
    _reusableRgbBuffer = null;
    _temporalBuffer.cancel();
    _multimodalBuffer.cancel();
    _signStabilizer.reset();
    _continuousSegmenter.reset();
    _continuousTranslationService.disposeWorker();
    _isharaWordService.dispose();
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
  Future<void> captureCloudFrameForTest(CameraImage image, int timestampMs) =>
      _captureCloudFrame(image, timestampMs);

  @visibleForTesting
  void maybeAutoTranslateCloudForTest(int timestampMs) =>
      _maybeAutoTranslateCloud(timestampMs);

  @visibleForTesting
  int get cloudBufferedFramesForTest => _cloudFrames.length;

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
    if (candidate == null || candidate.trim().isEmpty) {
      pendingCandidateRecord = null;
      islStabilizedLabel = null;
    } else {
      final trimmed = candidate.trim();
      pendingCandidateRecord = SignCandidate(
        id: ++_candidateSequence,
        label: trimmed,
        formattedLabel: formatSignLabel(trimmed),
        confidence: 0.9,
        timestampMs: 0,
        modeName: _mode.name,
        taskModeName: _mode == GestureRecognitionMode.asl
            ? _aslTaskMode.name
            : _islTaskMode.name,
        sessionGeneration: _generation,
      );
      islStabilizedLabel = trimmed;
    }
    _safeNotifyListeners();
  }

  Future<MlpEngine>? _engineCache;
  MlpEngine? _loadedEngine;
}
