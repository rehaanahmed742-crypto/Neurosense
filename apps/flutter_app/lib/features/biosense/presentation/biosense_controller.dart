import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../../gesturemind/presentation/preview_transform.dart';
import '../../mindpicture/data/object_detection.dart';
import '../../safepath/data/obstacle_alert_service.dart';
import '../data/audio_capture.dart';
import '../data/audio_features.dart';
import '../data/biosense_pose_service.dart';
import '../data/biosense_vision_service.dart';
import '../domain/audio_events.dart';
import '../domain/biosense_entity.dart';
import '../domain/detection_filter.dart';
import '../domain/multimodal_fusion.dart';
import '../domain/multi_object_tracker.dart';
import '../domain/pose_estimator.dart';
import '../domain/sound_radar.dart';
import '../domain/voice_activity_detector.dart';

enum BioSenseAudioBackend {
  yamnet521('YAMNet 521 (AudioSet)'),
  esc50Animal('ESC-50 Animal (10 classes)');

  const BioSenseAudioBackend(this.label);
  final String label;
}

enum BioSenseStatus {
  idle,
  starting,
  recording,
  analyzing,
  result,
  error,
  unsupported,
  paused,
}

/// Non-audio prediction summary retained only in memory for the current session.
class BioSenseHistoryEntry {
  const BioSenseHistoryEntry({
    required this.label,
    required this.confidence,
    required this.unknown,
    required this.featureCount,
    required this.timestamp,
  });

  final String label;
  final double confidence;
  final bool unknown;
  final int featureCount;
  final DateTime timestamp;
}

class _AudioIsolateRequest {
  const _AudioIsolateRequest({
    required this.bytes,
    required this.vad,
    required this.timestamp,
  });

  final Uint8List bytes;
  final VoiceActivityDetector vad;
  final DateTime timestamp;
}

class _AudioIsolateOutput {
  const _AudioIsolateOutput({
    required this.bundle,
    required this.vadResult,
  });

  final AudioFeaturesAndDiagnostics bundle;
  final VoiceActivityResult vadResult;
}

_AudioIsolateOutput _analyzeAudioIsolate(_AudioIsolateRequest request) {
  final bundle = wavBytesToFeaturesAndDiagnostics(request.bytes);
  final vadResult = request.vad.detect(bundle.wav, timestamp: request.timestamp);
  return _AudioIsolateOutput(bundle: bundle, vadResult: vadResult);
}

class _PendingVisionFrameMeta {
  const _PendingVisionFrameMeta({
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

/// Coordinates BioSense 2.0 across Live Vision, Audio Scan, Multimodal, and
/// Snapshot modes while preserving strict privacy and resource cleanup.
class BioSenseController extends ChangeNotifier {
  BioSenseController({
    AudioCapture? capture,
    Future<bool> Function()? microphonePermission,
    Future<String> Function()? temporaryPath,
    MlpEngine? engine,
    Future<MlpEngine> Function()? engineLoader,
    Duration maxRecordingDuration = defaultMaxRecordingDuration,
    BioSenseOperatingMode initialMode = BioSenseOperatingMode.audioScan,
    Future<BioSenseCameraSession> Function()? cameraSessionFactory,
    BioSenseLiveDetector? liveDetector,
    PoseEstimator? poseEstimator,
    BioSenseDetectionFilter detectionFilter = const BioSenseDetectionFilter(),
    MultiObjectTracker? tracker,
    VoiceActivityDetector voiceActivityDetector = const VoiceActivityDetector(),
    AudioEventClassifier? audioClassifier,
    BioSenseAudioBackend initialAudioBackend = BioSenseAudioBackend.yamnet521,
    MultimodalFusionEngine fusionEngine = const MultimodalFusionEngine(),
    this.minDetectionInterval = defaultMinDetectionInterval,
    DateTime Function()? clock,
    this.autoAnnounceEnabled = false,
    this.announcementCooldown = defaultAnnouncementCooldown,
    ObstacleAlertService? alertService,
    SoundRadarCooldownFilter? radarCooldownFilter,
  })  : _capture = capture,
        _permission = microphonePermission ?? _defaultPermission,
        _temporaryPath = temporaryPath ?? _defaultTemporaryPath,
        _engine = engine,
        _engineLoader = engineLoader,
        _maxRecordingDuration = maxRecordingDuration,
        mode = initialMode,
        _cameraSessionFactory = cameraSessionFactory,
        _injectedLiveDetector = liveDetector,
        _poseEstimator = poseEstimator ??
            (cameraSessionFactory == null &&
                    liveDetector == null &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android
                ? MediaPipePoseEstimator()
                : const DefaultUnbundledPoseEstimator()),
        _detectionFilter = detectionFilter,
        _injectedTracker = tracker,
        _liveTracker = tracker ?? MultiObjectTracker(minHitsToConfirm: 2),
        _snapshotTracker = tracker ?? MultiObjectTracker(minHitsToConfirm: 1),
        _voiceActivityDetector = voiceActivityDetector,
        _audioClassifier = audioClassifier,
        audioBackend = initialAudioBackend,
        _fusionEngine = fusionEngine,
        _clock = clock ?? DateTime.now,
        _alertService = alertService ?? MethodChannelObstacleAlertService(),
        _ownsAlertService = alertService == null,
        _radarCooldownFilter =
            radarCooldownFilter ?? SoundRadarCooldownFilter() {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    _rebuildFusedState();
  }

  static const Duration minRecordingDuration = Duration(milliseconds: 500);
  static const Duration defaultMaxRecordingDuration = Duration(seconds: 15);
  static const Duration defaultMinDetectionInterval = Duration(milliseconds: 400);
  static const Duration defaultAnnouncementCooldown = Duration(seconds: 4);
  static const Duration soundRadarWindowDuration = Duration(seconds: 1);
  static const Duration soundRadarLoopGap = Duration(milliseconds: 200);
  static const int maxHistoryEntries = 10;
  static const int maxRadarHistoryEntries = 20;
  static const List<String> defaultSupportedClasses = [
    'cat',
    'cow',
    'crow',
    'dog',
    'frog',
    'hen',
    'insects',
    'pig',
    'rooster',
    'sheep',
  ];

  late final AppLifecycleListener _lifecycleListener;

  AudioCapture? _capture;
  final Future<bool> Function() _permission;
  final Future<String> Function() _temporaryPath;
  final MlpEngine? _engine;
  final Future<MlpEngine> Function()? _engineLoader;
  final Duration _maxRecordingDuration;
  final Future<BioSenseCameraSession> Function()? _cameraSessionFactory;
  final BioSenseLiveDetector? _injectedLiveDetector;
  final PoseEstimator _poseEstimator;
  final BioSenseDetectionFilter _detectionFilter;
  final MultiObjectTracker? _injectedTracker;
  final MultiObjectTracker _liveTracker;
  final MultiObjectTracker _snapshotTracker;
  final VoiceActivityDetector _voiceActivityDetector;
  final AudioEventClassifier? _audioClassifier;
  final MultimodalFusionEngine _fusionEngine;
  final DateTime Function() _clock;
  final ObstacleAlertService _alertService;
  final bool _ownsAlertService;
  final SoundRadarCooldownFilter _radarCooldownFilter;

  Future<MlpEngine>? _engineCache;

  AudioCapture get _resolvedCapture => _capture ??= RecordAudioCapture();

  BioSenseOperatingMode mode;
  BioSenseStatus status = BioSenseStatus.idle;
  String? errorMessage;
  String? errorCode;
  GesturePrediction? prediction;
  int featureCount = 0;
  Duration recordingDuration = Duration.zero;
  List<BioSenseHistoryEntry> history = const [];

  // BioSense 2.0 vision, audio, VAD, and fusion state.
  BioSenseAudioBackend audioBackend;
  Duration minDetectionInterval;
  List<BioSenseEntity> entities = const [];
  BioSenseCounts counts = const BioSenseCounts();
  AudioClassificationResult? audioResult;
  VoiceActivityResult? voiceActivity;
  AudioInputDiagnostics? audioDiagnostics;
  late FusedBioSenseState fusedState;
  String? snapshotImagePath;
  Size? frameSize;
  int frameRotation = 0;
  bool frameMirrored = false;
  bool showBoundingBoxes = true;
  bool autoAnnounceEnabled;
  Duration announcementCooldown;
  int droppedThrottledFrames = 0;
  int processedFrames = 0;
  int rejectedFrames = 0;

  // Session & async generation guards.
  int _sessionGeneration = 0;
  int _audioGeneration = 0;
  int _visionGeneration = 0;
  int _radarGeneration = 0;

  // Deaf Sound Radar state & internals.
  bool soundRadarEnabled = false;
  SoundRadarAlert? activeRadarAlert;
  List<SoundRadarAlert> radarAlertsHistory = const [];
  Timer? _radarLoopTimer;
  Timer? _radarWindowTimer;
  bool _isRadarRecording = false;

  // Audio internals.
  String? _activeRecordingPath;
  Timer? _elapsedTimer;
  Timer? _maxDurationTimer;
  Timer? _audioExpiryTimer;
  Stopwatch? _recordingClock;
  bool _isAudioRecording = false;
  bool _isAudioAnalyzing = false;

  // Vision internals.
  BioSenseCameraSession? _cameraSession;
  BioSenseLiveDetector? _liveDetector;
  StreamSubscription<DetectionResult>? _detectionSubscription;
  final List<_PendingVisionFrameMeta> _pendingFrameMeta = [];
  DateTime? _lastFrameDispatchedAt;
  bool _inFlightDetection = false;
  bool _isCameraStreaming = false;
  bool _poseInitialized = false;
  bool _poseAvailable = false;
  bool _inFlightPose = false;
  DateTime? _lastPoseDispatchedAt;
  List<DetectedPose> _latestLivePoses = const [];
  DateTime? _latestLivePosesAt;
  YamnetAudioEventClassifier? _yamnetClassifier;
  final Stopwatch _frameClock = Stopwatch();
  int _lastTimestampMs = -1;

  // Voice announcement deduplication.
  String? _lastAutoAnnounceKey;
  DateTime? _lastAutoAnnounceAt;

  bool _disposed = false;

  bool get isRecording => status == BioSenseStatus.recording;
  bool get isPaused => status == BioSenseStatus.paused;
  bool get isAudioRecording => _isAudioRecording;
  bool get isAudioAnalyzing => _isAudioAnalyzing;
  bool get isCameraStreaming => _isCameraStreaming;
  bool get isCameraReady => _cameraSession != null;
  bool get isPoseModelAvailable => _poseAvailable;
  void setAudioBackend(BioSenseAudioBackend backend) {
    if (_disposed || audioBackend == backend) return;
    audioBackend = backend;
    _safeNotifyListeners();
  }
  CameraController? get previewController => _cameraSession?.controller;
  Duration get maxRecordingDuration => _maxRecordingDuration;
  List<String> get supportedClasses =>
      _audioClassifier?.supportedClasses ??
      _engine?.model.labels ??
      defaultSupportedClasses;

  static Future<bool> _defaultPermission() async =>
      (await Permission.microphone.request()).isGranted;

  static Future<String> _defaultTemporaryPath() async =>
      (await getTemporaryDirectory()).path;

  void _safeNotifyListeners() {
    if (!_disposed) notifyListeners();
  }

  void _deleteFileBestEffort(String? path) {
    if (path == null) return;
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {
      // Best-effort removal; no raw media is retained in app data.
    }
  }

  void _rebuildFusedState() {
    fusedState = _fusionEngine.fuse(
      mode: mode,
      now: _clock(),
      counts: counts,
      entities: entities,
      audioResult: audioResult,
      voiceActivity: voiceActivity,
    );
  }

  void _scheduleAudioExpiryRefresh() {
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;
    if (_disposed || mode != BioSenseOperatingMode.multimodal) return;
    if (audioResult == null && voiceActivity == null) return;
    _audioExpiryTimer = Timer(
      _fusionEngine.audioEvidenceTtl + const Duration(milliseconds: 50),
      () {
        if (_disposed || mode != BioSenseOperatingMode.multimodal) return;
        _rebuildFusedState();
        _safeNotifyListeners();
      },
    );
  }

  void _stopAudioTimers() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _maxDurationTimer?.cancel();
    _maxDurationTimer = null;
    _recordingClock?.stop();
    _recordingClock = null;
  }

  void _startRecordingTimers() {
    _stopAudioTimers();
    final clock = Stopwatch()..start();
    _recordingClock = clock;
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_disposed || !_isAudioRecording) return;
      recordingDuration = clock.elapsed;
      _safeNotifyListeners();
    });
    _maxDurationTimer = Timer(_maxRecordingDuration, () {
      if (_disposed || !_isAudioRecording) return;
      recordingDuration = _maxRecordingDuration;
      unawaited(stopAndAnalyze());
    });
  }

  Future<MlpEngine> _loadEngine() async {
    final injected = _engine;
    if (injected != null) return injected;
    final loader = _engineLoader;
    if (loader != null) return loader();
    final source =
        await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  void _cancelSoundRadarTimers() {
    _radarLoopTimer?.cancel();
    _radarLoopTimer = null;
    _radarWindowTimer?.cancel();
    _radarWindowTimer = null;
  }

  /// Switches operating mode cleanly, releasing any active camera or audio
  /// sessions, invalidating in-flight async callbacks, and resetting tracking.
  Future<void> setMode(BioSenseOperatingMode next) async {
    if (_disposed || next == mode) return;

    _sessionGeneration++;
    _audioGeneration++;
    _visionGeneration++;
    _radarGeneration++;
    _cancelSoundRadarTimers();
    soundRadarEnabled = false;
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;

    await _teardownAudioSession();
    await _teardownVisionSession();
    if (_disposed) return;

    _liveTracker.reset();
    _snapshotTracker.reset();
    _deleteFileBestEffort(snapshotImagePath);
    snapshotImagePath = null;

    errorMessage = null;
    errorCode = null;
    recordingDuration = Duration.zero;
    _lastAutoAnnounceKey = null;
    _lastAutoAnnounceAt = null;

    // Clear mode-inappropriate results.
    if (next == BioSenseOperatingMode.audioScan) {
      entities = const [];
      counts = const BioSenseCounts();
      frameSize = null;
      frameRotation = 0;
      frameMirrored = false;
      droppedThrottledFrames = 0;
      processedFrames = 0;
      rejectedFrames = 0;
    } else if (next == BioSenseOperatingMode.liveVision ||
        next == BioSenseOperatingMode.snapshot) {
      audioResult = null;
      voiceActivity = null;
      audioDiagnostics = null;
      prediction = null;
      featureCount = 0;
      entities = const [];
      counts = const BioSenseCounts();
      frameSize = null;
      droppedThrottledFrames = 0;
      processedFrames = 0;
      rejectedFrames = 0;
    } else {
      // Entering multimodal: reset vision frame state so stale vision boxes
      // from another mode are not carried over.
      entities = const [];
      counts = const BioSenseCounts();
      frameSize = null;
    }

    mode = next;
    status = BioSenseStatus.idle;
    _rebuildFusedState();
    _safeNotifyListeners();
  }

  /// Primary start action for the active [mode].
  Future<void> start() async {
    if (_disposed) return;
    switch (mode) {
      case BioSenseOperatingMode.audioScan:
        await _startAudioRecording();
      case BioSenseOperatingMode.liveVision:
      case BioSenseOperatingMode.multimodal:
        await startVision();
      case BioSenseOperatingMode.snapshot:
        await _ensureSnapshotCameraReady();
    }
  }

  /// Starts live camera streaming and object detection for [liveVision] or
  /// [multimodal] mode.
  Future<void> startVision() async {
    if (_disposed) return;
    if (mode != BioSenseOperatingMode.liveVision &&
        mode != BioSenseOperatingMode.multimodal) {
      return;
    }
    if (status == BioSenseStatus.starting || _isCameraStreaming) {
      return;
    }

    final gen = ++_visionGeneration;
    final sessionGen = _sessionGeneration;
    status = BioSenseStatus.starting;
    errorMessage = null;
    errorCode = null;
    _safeNotifyListeners();

    if (_cameraSessionFactory == null &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      status = BioSenseStatus.unsupported;
      errorMessage =
          'BioSense live camera inference is only available on Android and iOS.';
      _safeNotifyListeners();
      return;
    }

    BioSenseCameraSession? createdCamera;
    BioSenseLiveDetector? createdDetector;
    try {
      final session = _cameraSessionFactory != null
          ? await _cameraSessionFactory()
          : await CameraBioSenseSession.createDefault();
      createdCamera = session;
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        return;
      }

      await session.initialize();
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        return;
      }

      final detector = _injectedLiveDetector ?? MediaPipeBioSenseLiveDetector();
      if (_injectedLiveDetector == null) {
        createdDetector = detector;
      }
      await detector.initialize(runningMode: RunningMode.liveStream);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        if (createdDetector != null) await createdDetector.dispose();
        return;
      }

      await _ensurePoseInitialized();
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        if (createdDetector != null) await createdDetector.dispose();
        return;
      }

      _cameraSession = session;
      _liveDetector = detector;
      _pendingFrameMeta.clear();
      _inFlightDetection = false;
      _lastFrameDispatchedAt = null;
      _lastTimestampMs = -1;
      _frameClock
        ..reset()
        ..start();
      _liveTracker.reset();

      _detectionSubscription = detector.results.listen(
        (result) => _onDetectionResult(result, visionGen: gen),
        onError: (Object error, StackTrace stackTrace) =>
            _onDetectionError(error, visionGen: gen),
      );

      await session.startImageStream(_onCameraFrame);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await _teardownVisionSession();
        return;
      }

      _isCameraStreaming = true;
      status = BioSenseStatus.recording;
      _rebuildFusedState();
      _safeNotifyListeners();
    } on CameraPermissionException catch (error) {
      await _cleanupFailedVisionInit(createdCamera, createdDetector);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      status = BioSenseStatus.error;
      errorCode = 'permission';
      errorMessage =
          '${error.message}. Allow camera access in system settings.';
      _safeNotifyListeners();
    } catch (error) {
      await _cleanupFailedVisionInit(createdCamera, createdDetector);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      status = BioSenseStatus.error;
      errorCode = 'camera';
      errorMessage = 'Could not start camera vision pipeline: $error';
      _safeNotifyListeners();
    }
  }

  Future<void> _ensurePoseInitialized() async {
    if (!_poseEstimator.isModelAvailable) {
      _poseAvailable = false;
      return;
    }
    if (_poseInitialized) {
      _poseAvailable = true;
      return;
    }
    try {
      await _poseEstimator.initialize();
      _poseInitialized = true;
      _poseAvailable = true;
    } catch (_) {
      // Headless tests or environments lacking native MediaPipe Pose runtime
      // fall back cleanly to Unavailable posture without failing vision.
      _poseAvailable = false;
    }
  }

  Future<void> _cleanupFailedVisionInit(
    BioSenseCameraSession? createdCamera,
    BioSenseLiveDetector? createdDetector,
  ) async {
    await _teardownVisionSession();
    if (createdCamera != null && !identical(createdCamera, _cameraSession)) {
      try {
        await createdCamera.dispose();
      } catch (_) {}
    }
    if (createdDetector != null && !identical(createdDetector, _liveDetector)) {
      try {
        await createdDetector.dispose();
      } catch (_) {}
    }
  }

  Future<void> _ensureSnapshotCameraReady() async {
    if (_disposed || mode != BioSenseOperatingMode.snapshot) return;
    if (_cameraSession != null && _liveDetector != null) {
      status = BioSenseStatus.recording;
      _safeNotifyListeners();
      return;
    }

    final gen = ++_visionGeneration;
    final sessionGen = _sessionGeneration;
    status = BioSenseStatus.starting;
    errorMessage = null;
    errorCode = null;
    _safeNotifyListeners();

    if (_cameraSessionFactory == null &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      status = BioSenseStatus.unsupported;
      errorMessage =
          'BioSense camera snapshot is only available on Android and iOS.';
      _safeNotifyListeners();
      return;
    }

    BioSenseCameraSession? createdCamera;
    BioSenseLiveDetector? createdDetector;
    try {
      final session = _cameraSessionFactory != null
          ? await _cameraSessionFactory()
          : await CameraBioSenseSession.createDefault();
      createdCamera = session;
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        return;
      }
      await session.initialize();
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        return;
      }

      final detector = _injectedLiveDetector ?? MediaPipeBioSenseLiveDetector();
      if (_injectedLiveDetector == null) {
        createdDetector = detector;
      }
      await detector.initialize(runningMode: RunningMode.image);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        if (createdDetector != null) await createdDetector.dispose();
        return;
      }

      await _ensurePoseInitialized();
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        await session.dispose();
        if (createdDetector != null) await createdDetector.dispose();
        return;
      }

      _cameraSession = session;
      _liveDetector = detector;
      status = BioSenseStatus.recording;
      _safeNotifyListeners();
    } on CameraPermissionException catch (error) {
      await _cleanupFailedVisionInit(createdCamera, createdDetector);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      status = BioSenseStatus.error;
      errorCode = 'permission';
      errorMessage =
          '${error.message}. Allow camera access in system settings.';
      _safeNotifyListeners();
    } catch (error) {
      await _cleanupFailedVisionInit(createdCamera, createdDetector);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      status = BioSenseStatus.error;
      errorCode = 'camera';
      errorMessage = 'Could not prepare snapshot camera: $error';
      _safeNotifyListeners();
    }
  }

  /// Captures a single photo in [BioSenseOperatingMode.snapshot] mode, runs
  /// still-image detection, deletes any previously owned snapshot file, and
  /// updates [entities], [counts], and [fusedState].
  Future<void> captureSnapshot() async {
    if (_disposed) return;
    if (mode != BioSenseOperatingMode.snapshot) {
      await setMode(BioSenseOperatingMode.snapshot);
      if (_disposed) return;
    }

    if (_cameraSession == null || _liveDetector == null) {
      await _ensureSnapshotCameraReady();
      if (_disposed || status == BioSenseStatus.error || status == BioSenseStatus.unsupported) {
        return;
      }
    }

    final camera = _cameraSession;
    final detector = _liveDetector;
    if (camera == null || detector == null) return;

    final gen = _visionGeneration;
    final sessionGen = _sessionGeneration;
    status = BioSenseStatus.analyzing;
    errorMessage = null;
    errorCode = null;
    _safeNotifyListeners();

    String? capturedPath;
    try {
      capturedPath = await camera.takePicture();
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        _deleteFileBestEffort(capturedPath);
        return;
      }

      final isFront = camera.description.lensDirection == CameraLensDirection.front;
      final rotation = MediaPipeBioSenseLiveDetector.computeUprightRotationDegrees(
        sensorOrientation: camera.description.sensorOrientation,
        isFrontCamera: isFront,
        deviceOrientation: camera.deviceOrientation,
      );
      final mirrored = previewIsMirrored(isFrontCamera: isFront);

      final result = await detector.detectFile(
        capturedPath,
        rotationDegrees: rotation,
      );
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        _deleteFileBestEffort(capturedPath);
        return;
      }

      final previousSnapshot = snapshotImagePath;
      snapshotImagePath = capturedPath;
      if (previousSnapshot != null && previousSnapshot != capturedPath) {
        _deleteFileBestEffort(previousSnapshot);
      }

      final rawW = result.imageWidth > 0 ? result.imageWidth : 640;
      final rawH = result.imageHeight > 0 ? result.imageHeight : 480;
      final tracker = _injectedTracker ?? _snapshotTracker;
      tracker.reset();

      final filtered = _detectionFilter.filter(
        objects: result.objects,
        imageWidth: rawW,
        imageHeight: rawH,
      );

      final poseMap = await _estimatePoseMap(
        imagePath: capturedPath,
        filtered: filtered,
        imageWidth: rawW,
        imageHeight: rawH,
      );
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }

      final snap = tracker.update(
        filtered: filtered,
        imageWidth: rawW,
        imageHeight: rawH,
        timestamp: _clock(),
        poseByDetectionIndex: poseMap,
        poseModelAvailable: _poseAvailable,
      );

      entities = snap.entities;
      counts = snap.counts;
      frameSize = Size(rawW.toDouble(), rawH.toDouble());
      frameRotation = rotation;
      frameMirrored = mirrored;
      processedFrames++;
      status = BioSenseStatus.result;
      _rebuildFusedState();
      _maybeAutoAnnounce();
      _safeNotifyListeners();
    } catch (error) {
      _deleteFileBestEffort(capturedPath);
      if (_disposed || gen != _visionGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      status = BioSenseStatus.error;
      errorCode = 'camera';
      errorMessage = 'Could not capture and analyse snapshot: $error';
      _safeNotifyListeners();
    }
  }

  Future<Map<int, BioSensePosture>> _estimatePoseMap({
    required String imagePath,
    required DetectionFilterResult filtered,
    required int imageWidth,
    required int imageHeight,
  }) async {
    if (!_poseAvailable) return const {};
    final people = <BioSenseEntity>[
      for (var i = 0; i < filtered.detections.length; i++)
        if (filtered.detections[i].category == BioSenseCategory.person)
          BioSenseEntity(
            trackId: 'det_$i',
            category: BioSenseCategory.person,
            modelClass: filtered.detections[i].modelClass,
            confidence: filtered.detections[i].confidence,
            boundingBox: filtered.detections[i].box,
            horizontalPosition: filtered.detections[i].horizontalPosition,
            firstDetectedAt: _clock(),
            lastDetectedAt: _clock(),
            visibilityStatus: BioSenseVisibilityStatus.visible,
            motionStatus: BioSenseMotionStatus.unknown,
            motionDirection: BioSenseMotionDirection.unknown,
            posture: BioSensePosture.unknown,
            evidenceSource: 'camera',
            modelVersion: BioSenseVisualCatalog.detectorModelVersion,
          ),
    ];
    if (people.isEmpty) return const {};
    try {
      final poses = await _poseEstimator.estimatePoses(imagePath);
      return _mapPosesToDetectionIndices(
        poses: poses,
        people: people,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
      );
    } catch (_) {
      return const {};
    }
  }

  Map<int, BioSensePosture> _mapPosesToDetectionIndices({
    required List<DetectedPose> poses,
    required List<BioSenseEntity> people,
    required int imageWidth,
    required int imageHeight,
  }) {
    if (poses.isEmpty || people.isEmpty) return const {};
    final matched = matchPosesToPeople(
      poses: poses,
      people: people,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
    return {
      for (final entry in matched.entries)
        if (entry.key.startsWith('det_'))
          int.parse(entry.key.substring(4)): entry.value,
    };
  }

  void _onCameraFrame(CameraImage image) {
    final detector = _liveDetector;
    final camera = _cameraSession;
    if (_disposed || !_isCameraStreaming || detector == null || camera == null) {
      return;
    }
    if (status == BioSenseStatus.paused) return;

    final now = _clock();
    final lastAt = _lastFrameDispatchedAt;
    if (lastAt != null && now.difference(lastAt) < minDetectionInterval) {
      droppedThrottledFrames++;
      return;
    }
    if (_inFlightDetection) {
      // Allow recovery if a previous native callback stalled > 2s.
      final oldest = _pendingFrameMeta.isNotEmpty ? _pendingFrameMeta.first : null;
      if (oldest == null ||
          now.difference(oldest.dispatchedAt) < const Duration(seconds: 2)) {
        droppedThrottledFrames++;
        return;
      }
      _pendingFrameMeta.clear();
      _inFlightDetection = false;
    }

    final isFront = camera.description.lensDirection == CameraLensDirection.front;
    final rotation = MediaPipeBioSenseLiveDetector.computeUprightRotationDegrees(
      sensorOrientation: camera.description.sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: camera.deviceOrientation,
    );
    final mirrored = previewIsMirrored(isFrontCamera: isFront);

    var ts = _frameClock.elapsedMilliseconds;
    if (ts <= _lastTimestampMs) ts = _lastTimestampMs + 1;
    _lastTimestampMs = ts;

    try {
      final visionImage = MediaPipeBioSenseLiveDetector.visionImageFromFrame(image);
      _lastFrameDispatchedAt = now;
      _inFlightDetection = true;
      _pendingFrameMeta.add(
        _PendingVisionFrameMeta(
          rawWidth: image.width,
          rawHeight: image.height,
          rotationDegrees: rotation,
          mirror: mirrored,
          dispatchedAt: now,
        ),
      );
      while (_pendingFrameMeta.length > 8) {
        _pendingFrameMeta.removeAt(0);
      }

      detector.detectAsync(
        visionImage,
        timestampMilliseconds: ts,
        rotationDegrees: rotation,
      );

      // Run PoseLandmarker throttled (>= 800 ms) only when people are tracked.
      final poseEst = _poseEstimator;
      if (_poseAvailable &&
          poseEst is MediaPipePoseEstimator &&
          !_inFlightPose &&
          counts.visiblePeople > 0 &&
          (_lastPoseDispatchedAt == null ||
              now.difference(_lastPoseDispatchedAt!) >=
                  const Duration(milliseconds: 800))) {
        _inFlightPose = true;
        _lastPoseDispatchedAt = now;
        final visionGen = _visionGeneration;
        unawaited(
          poseEst
              .estimateVisionImage(visionImage, rotationDegrees: rotation)
              .then((poses) {
            if (!_disposed && visionGen == _visionGeneration) {
              _latestLivePoses = poses;
              _latestLivePosesAt = _clock();
            }
          }).catchError((_) {}).whenComplete(() {
            _inFlightPose = false;
          }),
        );
      }
    } catch (_) {
      if (_pendingFrameMeta.isNotEmpty) {
        _pendingFrameMeta.removeLast();
      }
      _inFlightDetection = false;
      rejectedFrames++;
    }
  }

  @visibleForTesting
  void processFrameForTest(CameraImage image) => _onCameraFrame(image);

  @visibleForTesting
  void processDetectionResultForTest(
    DetectionResult result, {
    int rotationDegrees = 0,
    bool mirror = false,
  }) {
    _pendingFrameMeta.add(
      _PendingVisionFrameMeta(
        rawWidth: result.imageWidth,
        rawHeight: result.imageHeight,
        rotationDegrees: rotationDegrees,
        mirror: mirror,
        dispatchedAt: _clock(),
      ),
    );
    _onDetectionResult(result, visionGen: _visionGeneration);
  }

  void _onDetectionResult(DetectionResult result, {required int visionGen}) {
    _inFlightDetection = false;
    if (_disposed || visionGen != _visionGeneration || status == BioSenseStatus.paused) {
      _pendingFrameMeta.clear();
      return;
    }

    final meta = _pendingFrameMeta.isNotEmpty ? _pendingFrameMeta.removeAt(0) : null;
    final rotation = meta?.rotationDegrees ?? frameRotation;
    final mirrored = meta?.mirror ?? frameMirrored;

    final quarterTurns = ((rotation ~/ 90) % 4 + 4) % 4;
    final srcW = result.imageWidth > 0 ? result.imageWidth : (meta?.rawWidth ?? 0);
    final srcH = result.imageHeight > 0 ? result.imageHeight : (meta?.rawHeight ?? 0);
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

    final transformedObjects = <DetectedObject>[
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

    final filtered = _detectionFilter.filter(
      objects: transformedObjects,
      imageWidth: uprightW,
      imageHeight: uprightH,
    );

    final nowTs = _clock();
    Map<int, BioSensePosture> livePoseMap = const {};
    if (_poseAvailable &&
        _latestLivePoses.isNotEmpty &&
        _latestLivePosesAt != null &&
        nowTs.difference(_latestLivePosesAt!) <= const Duration(seconds: 2)) {
      final personEntities = <BioSenseEntity>[
        for (var i = 0; i < filtered.detections.length; i++)
          if (filtered.detections[i].category == BioSenseCategory.person)
            BioSenseEntity(
              trackId: 'det_$i',
              category: BioSenseCategory.person,
              modelClass: filtered.detections[i].modelClass,
              confidence: filtered.detections[i].confidence,
              boundingBox: filtered.detections[i].box,
              horizontalPosition: filtered.detections[i].horizontalPosition,
              firstDetectedAt: nowTs,
              lastDetectedAt: nowTs,
              visibilityStatus: BioSenseVisibilityStatus.visible,
              motionStatus: BioSenseMotionStatus.unknown,
              motionDirection: BioSenseMotionDirection.unknown,
              posture: BioSensePosture.unknown,
              evidenceSource: 'camera',
              modelVersion: BioSenseVisualCatalog.detectorModelVersion,
            ),
      ];
      livePoseMap = _mapPosesToDetectionIndices(
        poses: _latestLivePoses,
        people: personEntities,
        imageWidth: uprightW,
        imageHeight: uprightH,
      );
    }

    final snap = _liveTracker.update(
      filtered: filtered,
      imageWidth: uprightW,
      imageHeight: uprightH,
      timestamp: nowTs,
      poseByDetectionIndex: livePoseMap,
      poseModelAvailable: _poseAvailable,
    );

    entities = snap.entities;
    counts = snap.counts;
    if (uprightW > 0 && uprightH > 0) {
      frameSize = Size(uprightW.toDouble(), uprightH.toDouble());
    }
    frameRotation = rotation;
    frameMirrored = mirrored;
    processedFrames++;
    _rebuildFusedState();
    _maybeAutoAnnounce();
    _safeNotifyListeners();
  }

  void _onDetectionError(Object error, {required int visionGen}) {
    _inFlightDetection = false;
    if (_disposed || visionGen != _visionGeneration) return;
    rejectedFrames++;
  }

  /// Pauses active live camera streaming while preserving current summary/state.
  Future<void> pauseVision() async {
    if (_disposed) return;
    if (mode != BioSenseOperatingMode.liveVision &&
        mode != BioSenseOperatingMode.multimodal) {
      return;
    }
    if (status == BioSenseStatus.paused || status == BioSenseStatus.idle) return;

    _visionGeneration++;
    _isCameraStreaming = false;
    _inFlightDetection = false;
    _pendingFrameMeta.clear();
    try {
      if (_cameraSession != null && _cameraSession!.isStreamingImages) {
        await _cameraSession!.stopImageStream();
      }
    } catch (_) {}
    if (_disposed) return;
    status = BioSenseStatus.paused;
    _safeNotifyListeners();
  }

  /// Resumes a paused live camera stream.
  Future<void> resumeVision() async {
    if (_disposed || status != BioSenseStatus.paused) return;
    if (mode != BioSenseOperatingMode.liveVision &&
        mode != BioSenseOperatingMode.multimodal) {
      return;
    }

    final session = _cameraSession;
    if (session == null || _liveDetector == null) {
      await startVision();
      return;
    }

    final gen = ++_visionGeneration;
    try {
      _lastFrameDispatchedAt = null;
      _inFlightDetection = false;
      await session.startImageStream(_onCameraFrame);
      if (_disposed || gen != _visionGeneration) return;
      _isCameraStreaming = true;
      status = BioSenseStatus.recording;
      _safeNotifyListeners();
    } catch (_) {
      await _teardownVisionSession();
      if (!_disposed) {
        await startVision();
      }
    }
  }

  /// Stops all active camera and microphone sessions cleanly without losing
  /// already-computed text results.
  Future<void> stop() async {
    if (_disposed) return;
    _sessionGeneration++;
    _audioGeneration++;
    _visionGeneration++;
    _radarGeneration++;
    _cancelSoundRadarTimers();
    soundRadarEnabled = false;
    await _teardownAudioSession();
    await _teardownVisionSession();
    if (_disposed) return;
    recordingDuration = Duration.zero;
    status = BioSenseStatus.idle;
    _rebuildFusedState();
    _safeNotifyListeners();
  }

  /// Evaluates [result] for critical Sound Radar triggers and emits haptic/visual
  /// alerts if the category passes [SoundRadarCooldownFilter].
  void _evaluateRadarResult(AudioClassificationResult result) {
    if (_disposed) return;
    final now = _clock();
    final alerts = SoundRadarDetector.evaluate(result, now: now);
    if (alerts.isEmpty) return;
    final emitted = _radarCooldownFilter.filter(alerts, now: now);
    if (emitted.isEmpty) return;
    final top = emitted.first;
    activeRadarAlert = top;
    radarAlertsHistory = List.unmodifiable(
      [...emitted, ...radarAlertsHistory].take(maxRadarHistoryEntries),
    );
    unawaited(_alertService.vibrate(top.isHighUrgency ? 'high' : 'medium'));
  }

  /// Clears the currently displayed Sound Radar banner while preserving session history.
  void dismissRadarAlert() {
    if (_disposed || activeRadarAlert == null) return;
    activeRadarAlert = null;
    _safeNotifyListeners();
  }

  @visibleForTesting
  void processRadarClassificationForTest(AudioClassificationResult result) {
    if (_disposed) return;
    _evaluateRadarResult(result);
    _safeNotifyListeners();
  }

  /// Starts continuous on-device Deaf Sound Radar monitoring using ~1.0 s
  /// windows analyzed with [BioSenseAudioBackend.yamnet521].
  Future<void> startSoundRadar() async {
    if (_disposed || soundRadarEnabled) return;
    audioBackend = BioSenseAudioBackend.yamnet521;
    errorMessage = null;
    errorCode = null;

    if (defaultTargetPlatform != TargetPlatform.android) {
      if (mode == BioSenseOperatingMode.audioScan) {
        status = BioSenseStatus.unsupported;
      }
      errorMessage =
          'BioSense microphone inference is only verified on Android in this build.';
      _safeNotifyListeners();
      return;
    }

    final gen = ++_radarGeneration;
    final sessionGen = _sessionGeneration;
    try {
      final granted = await _permission();
      if (_disposed || gen != _radarGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (!granted) {
        if (mode == BioSenseOperatingMode.audioScan) {
          status = BioSenseStatus.error;
        }
        errorCode = 'permission';
        errorMessage =
            'Microphone permission was denied. Allow microphone access in system settings.';
        _safeNotifyListeners();
        return;
      }

      final recorderGranted = await _resolvedCapture.hasPermission();
      if (_disposed || gen != _radarGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (!recorderGranted) {
        if (mode == BioSenseOperatingMode.audioScan) {
          status = BioSenseStatus.error;
        }
        errorCode = 'permission';
        errorMessage = 'The audio recorder reports no microphone permission.';
        _safeNotifyListeners();
        return;
      }

      soundRadarEnabled = true;
      _safeNotifyListeners();
      unawaited(_runSoundRadarWindow(radarGen: gen, sessionGen: sessionGen));
    } catch (error) {
      soundRadarEnabled = false;
      errorCode = 'recording';
      errorMessage = 'Could not start Sound Radar: $error';
      _safeNotifyListeners();
    }
  }

  /// Stops Deaf Sound Radar monitoring and tears down any in-progress radar capture.
  Future<void> stopSoundRadar() async {
    if (_disposed) return;
    _radarGeneration++;
    _cancelSoundRadarTimers();
    final wasEnabled = soundRadarEnabled;
    soundRadarEnabled = false;
    if (_isRadarRecording) {
      _audioGeneration++;
      await _teardownAudioSession();
    }
    if (wasEnabled && !_disposed) {
      _safeNotifyListeners();
    }
  }

  /// Toggles Deaf Sound Radar monitoring on or off.
  Future<void> toggleSoundRadar() =>
      soundRadarEnabled ? stopSoundRadar() : startSoundRadar();

  void _scheduleNextRadarCycle({
    required int radarGen,
    required int sessionGen,
  }) {
    if (_disposed ||
        !soundRadarEnabled ||
        radarGen != _radarGeneration ||
        sessionGen != _sessionGeneration ||
        status == BioSenseStatus.paused) {
      return;
    }
    _radarLoopTimer?.cancel();
    _radarLoopTimer = Timer(soundRadarLoopGap, () {
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }
      unawaited(_runSoundRadarWindow(radarGen: radarGen, sessionGen: sessionGen));
    });
  }

  Future<void> _runSoundRadarWindow({
    required int radarGen,
    required int sessionGen,
  }) async {
    if (_disposed ||
        !soundRadarEnabled ||
        radarGen != _radarGeneration ||
        sessionGen != _sessionGeneration ||
        status == BioSenseStatus.paused) {
      return;
    }
    if (_isAudioRecording || _isAudioAnalyzing) {
      _scheduleNextRadarCycle(radarGen: radarGen, sessionGen: sessionGen);
      return;
    }

    final gen = ++_audioGeneration;
    try {
      final directory = await _temporaryPath();
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          gen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }
      final recordingPath = '$directory/neurosense_biosense_radar.wav';
      _activeRecordingPath = recordingPath;
      await _resolvedCapture.startWav(
        path: recordingPath,
        sampleRate: 16000,
        channels: 1,
      );
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          gen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        try {
          final stoppedPath = await _capture?.stop();
          _deleteFileBestEffort(stoppedPath);
        } catch (_) {}
        _deleteFileBestEffort(recordingPath);
        _activeRecordingPath = null;
        return;
      }

      _isAudioRecording = true;
      _isRadarRecording = true;
      _safeNotifyListeners();

      _radarWindowTimer?.cancel();
      _radarWindowTimer = Timer(soundRadarWindowDuration, () {
        unawaited(
          _completeSoundRadarWindow(
            radarGen: radarGen,
            audioGen: gen,
            sessionGen: sessionGen,
          ),
        );
      });
    } catch (error) {
      _isAudioRecording = false;
      _isRadarRecording = false;
      _deleteFileBestEffort(_activeRecordingPath);
      _activeRecordingPath = null;
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }
      soundRadarEnabled = false;
      errorCode = 'recording';
      errorMessage = 'Sound Radar error: $error';
      _safeNotifyListeners();
    }
  }

  Future<void> _completeSoundRadarWindow({
    required int radarGen,
    required int audioGen,
    required int sessionGen,
  }) async {
    if (_disposed || !_isRadarRecording) return;
    _isAudioRecording = false;
    _isRadarRecording = false;
    _isAudioAnalyzing = true;

    String? path;
    try {
      path = await _resolvedCapture.stop();
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          audioGen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }
      if (path == null) {
        _scheduleNextRadarCycle(radarGen: radarGen, sessionGen: sessionGen);
        return;
      }

      final bytes = await File(path).readAsBytes();
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          audioGen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }

      final analysisTime = _clock();
      final isoOutput = await compute(
        _analyzeAudioIsolate,
        _AudioIsolateRequest(
          bytes: bytes,
          vad: _voiceActivityDetector,
          timestamp: analysisTime,
        ),
      );
      if (_disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          audioGen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }

      final bundle = isoOutput.bundle;
      audioDiagnostics = bundle.diagnostics;
      voiceActivity = isoOutput.vadResult;

      final classifiedTuple = await _classifyAudioBundle(
        bundle: bundle,
        gen: audioGen,
        sessionGen: sessionGen,
      );
      if (classifiedTuple == null ||
          _disposed ||
          !soundRadarEnabled ||
          radarGen != _radarGeneration ||
          audioGen != _audioGeneration ||
          sessionGen != _sessionGeneration) {
        return;
      }

      final classified = classifiedTuple.$1;
      audioResult = classified;
      _evaluateRadarResult(classified);
      _rebuildFusedState();
      _scheduleAudioExpiryRefresh();
      _safeNotifyListeners();
      _scheduleNextRadarCycle(radarGen: radarGen, sessionGen: sessionGen);
    } on AudioFeatureException {
      if (!_disposed &&
          soundRadarEnabled &&
          radarGen == _radarGeneration &&
          sessionGen == _sessionGeneration) {
        _scheduleNextRadarCycle(radarGen: radarGen, sessionGen: sessionGen);
      }
    } catch (_) {
      if (!_disposed &&
          soundRadarEnabled &&
          radarGen == _radarGeneration &&
          sessionGen == _sessionGeneration) {
        _scheduleNextRadarCycle(radarGen: radarGen, sessionGen: sessionGen);
      }
    } finally {
      _isAudioAnalyzing = false;
      _deleteFileBestEffort(path);
      if (_activeRecordingPath != null && _activeRecordingPath != path) {
        _deleteFileBestEffort(_activeRecordingPath);
      }
      _activeRecordingPath = null;
    }
  }

  /// Starts a short microphone scan window in [BioSenseOperatingMode.multimodal].
  Future<void> scanAudioWindow() async {
    if (_disposed) return;
    if (mode == BioSenseOperatingMode.audioScan) {
      await _startAudioRecording();
      return;
    }
    if (mode != BioSenseOperatingMode.multimodal) return;
    await _startAudioRecording();
  }

  Future<void> _startAudioRecording() async {
    if (_disposed) return;
    if (_isAudioRecording || _isAudioAnalyzing) return;
    if (mode == BioSenseOperatingMode.audioScan &&
        (status == BioSenseStatus.starting ||
            status == BioSenseStatus.recording ||
            status == BioSenseStatus.analyzing)) {
      return;
    }

    final gen = ++_audioGeneration;
    final sessionGen = _sessionGeneration;
    final isAudioOnly = mode == BioSenseOperatingMode.audioScan;

    if (isAudioOnly) {
      status = BioSenseStatus.starting;
      prediction = null;
      featureCount = 0;
    }
    errorMessage = null;
    errorCode = null;
    recordingDuration = Duration.zero;
    _safeNotifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      if (isAudioOnly) {
        status = BioSenseStatus.unsupported;
      }
      errorMessage =
          'BioSense microphone inference is only verified on Android in this build.';
      _safeNotifyListeners();
      return;
    }

    try {
      final granted = await _permission();
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (!granted) {
        if (isAudioOnly) status = BioSenseStatus.error;
        errorCode = 'permission';
        errorMessage =
            'Microphone permission was denied. Allow microphone access in system settings.';
        _safeNotifyListeners();
        return;
      }

      final recorderGranted = await _resolvedCapture.hasPermission();
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (!recorderGranted) {
        if (isAudioOnly) status = BioSenseStatus.error;
        errorCode = 'permission';
        errorMessage = 'The audio recorder reports no microphone permission.';
        _safeNotifyListeners();
        return;
      }

      final directory = await _temporaryPath();
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      final recordingPath = '$directory/neurosense_biosense.wav';
      _activeRecordingPath = recordingPath;
      await _resolvedCapture.startWav(
        path: recordingPath,
        sampleRate: 44100,
        channels: 1,
      );
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        try {
          final stoppedPath = await _capture?.stop();
          _deleteFileBestEffort(stoppedPath);
        } catch (_) {}
        _deleteFileBestEffort(recordingPath);
        _activeRecordingPath = null;
        return;
      }

      _isAudioRecording = true;
      _startRecordingTimers();
      if (isAudioOnly) {
        status = BioSenseStatus.recording;
      }
      _safeNotifyListeners();
    } catch (error) {
      _stopAudioTimers();
      _isAudioRecording = false;
      _deleteFileBestEffort(_activeRecordingPath);
      _activeRecordingPath = null;
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (isAudioOnly) status = BioSenseStatus.error;
      errorCode = 'recording';
      errorMessage = 'Could not start recording: $error';
      _safeNotifyListeners();
    }
  }

  Future<void> stopAndAnalyze() async {
    if (_disposed || !_isAudioRecording) return;
    final gen = _audioGeneration;
    final sessionGen = _sessionGeneration;
    final isAudioOnly = mode == BioSenseOperatingMode.audioScan;

    _stopAudioTimers();
    _isAudioRecording = false;
    _isAudioAnalyzing = true;
    if (isAudioOnly) {
      status = BioSenseStatus.analyzing;
    }
    _safeNotifyListeners();

    String? path;
    try {
      path = await _resolvedCapture.stop();
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (path == null) {
        if (isAudioOnly) status = BioSenseStatus.error;
        errorCode = 'recording';
        errorMessage = 'The recorder returned no audio file.';
        _safeNotifyListeners();
        return;
      }

      final bytes = await File(path).readAsBytes();
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }

      final analysisTime = _clock();
      final isoOutput = await compute(
        _analyzeAudioIsolate,
        _AudioIsolateRequest(
          bytes: bytes,
          vad: _voiceActivityDetector,
          timestamp: analysisTime,
        ),
      );
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }

      final bundle = isoOutput.bundle;
      featureCount = bundle.features.length;
      audioDiagnostics = bundle.diagnostics;
      voiceActivity = isoOutput.vadResult;

      final classifiedTuple = await _classifyAudioBundle(
        bundle: bundle,
        gen: gen,
        sessionGen: sessionGen,
      );
      if (classifiedTuple == null) return;
      final classified = classifiedTuple.$1;
      final legacyPrediction = classifiedTuple.$2;

      audioResult = classified;
      prediction = legacyPrediction;
      _evaluateRadarResult(classified);

      history = List.unmodifiable(
        [
          BioSenseHistoryEntry(
            label: legacyPrediction.label,
            confidence: legacyPrediction.confidence,
            unknown: legacyPrediction.unknown,
            featureCount: featureCount,
            timestamp: analysisTime,
          ),
          ...history,
        ].take(maxHistoryEntries),
      );

      if (isAudioOnly) {
        status = BioSenseStatus.result;
      }
      _rebuildFusedState();
      _scheduleAudioExpiryRefresh();

      AppFeedback.medium();
      unawaited(
        AppVoice.announce(
          legacyPrediction.unknown
              ? 'Uncertain sound'
              : 'Possible class ${legacyPrediction.label}',
        ),
      );
      _maybeAutoAnnounce();
      _safeNotifyListeners();
    } on AudioFeatureException catch (error) {
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (isAudioOnly) status = BioSenseStatus.error;
      errorCode = 'audio';
      if (error.message.contains('too short') ||
          error.message.contains('not enough frames')) {
        errorMessage =
            'Recording was too short (< 0.5 s) or had too few audio frames. '
            'Please record at least 1–2 seconds of sound and try again.';
      } else {
        errorMessage = 'Could not analyse the recording: ${error.message}';
      }
      _safeNotifyListeners();
    } catch (error) {
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return;
      }
      if (isAudioOnly) status = BioSenseStatus.error;
      errorCode = 'analysis';
      errorMessage = 'Could not analyse the recording: $error';
      _safeNotifyListeners();
    } finally {
      _isAudioAnalyzing = false;
      // Privacy: never retain raw audio recordings after inference or failure.
      _deleteFileBestEffort(path);
      if (_activeRecordingPath != null && _activeRecordingPath != path) {
        _deleteFileBestEffort(_activeRecordingPath);
      }
      _activeRecordingPath = null;
    }
  }

  GesturePrediction _predictionFromAudioResult(
    AudioClassificationResult classified, {
    required List<String> fallbackLabels,
    double threshold = 0.5,
  }) {
    final top = classified.topPrediction;
    final labels = classified.predictions.isNotEmpty
        ? classified.predictions.map((p) => p.label).toList(growable: false)
        : fallbackLabels;
    final probs = classified.predictions.isNotEmpty
        ? classified.predictions.map((p) => p.confidence).toList(growable: false)
        : List<double>.filled(labels.length, 0.0);
    if (top == null) {
      return GesturePrediction(
        label: 'unknown',
        confidence: 0.0,
        probabilities: probs,
        unknown: true,
        labels: labels,
        threshold: threshold,
      );
    }
    return GesturePrediction(
      label: classified.isUncertain ? 'unknown' : top.label,
      confidence: top.confidence,
      probabilities: probs,
      unknown: classified.isUncertain,
      labels: labels,
      threshold: threshold,
    );
  }

  Future<(AudioClassificationResult, GesturePrediction)?> _classifyAudioBundle({
    required AudioFeaturesAndDiagnostics bundle,
    required int gen,
    required int sessionGen,
  }) async {
    if (_audioClassifier != null) {
      final classified = await _audioClassifier.classify(
        bundle.wav,
        bundle.features,
        bundle.diagnostics,
      );
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return null;
      }
      final legacyPrediction = _predictionFromAudioResult(
        classified,
        fallbackLabels: _audioClassifier.supportedClasses,
      );
      return (classified, legacyPrediction);
    }

    if (_engine == null &&
        _engineLoader == null &&
        audioBackend == BioSenseAudioBackend.yamnet521 &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      AudioClassificationResult? yamnetClassified;
      try {
        _yamnetClassifier ??= YamnetAudioEventClassifier(clock: _clock);
        yamnetClassified = await _yamnetClassifier!.classify(
          bundle.wav,
          bundle.features,
          bundle.diagnostics,
        );
      } on MissingPluginException {
        yamnetClassified = null;
      } on PlatformException {
        yamnetClassified = null;
      }
      if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
        return null;
      }
      if (yamnetClassified != null) {
        final legacyPrediction = _predictionFromAudioResult(
          yamnetClassified,
          fallbackLabels: _yamnetClassifier!.supportedClasses,
          threshold: _yamnetClassifier!.confidenceThreshold,
        );
        return (yamnetClassified, legacyPrediction);
      }
    }

    return _classifyWithEsc50(
      bundle: bundle,
      gen: gen,
      sessionGen: sessionGen,
    );
  }

  Future<(AudioClassificationResult, GesturePrediction)?> _classifyWithEsc50({
    required AudioFeaturesAndDiagnostics bundle,
    required int gen,
    required int sessionGen,
  }) async {
    _engineCache ??= _loadEngine();
    final engine = await _engineCache!;
    if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
      return null;
    }
    final classifier = Esc50AudioEventClassifier(
      engine: engine,
      clock: _clock,
    );
    final classified = await classifier.classify(
      bundle.wav,
      bundle.features,
      bundle.diagnostics,
    );
    if (_disposed || gen != _audioGeneration || sessionGen != _sessionGeneration) {
      return null;
    }
    final legacy = bundle.diagnostics.isNearSilence
        ? GesturePrediction(
            label: 'unknown',
            confidence: 0.0,
            probabilities: List<double>.filled(engine.model.labels.length, 0.0),
            unknown: true,
            labels: engine.model.labels,
            threshold: 0.5,
          )
        : engine.classify(bundle.features, threshold: 0.5);
    return (classified, legacy);
  }

  /// Speaks the current deterministic [FusedBioSenseState.summaryText] on demand.
  Future<void> speakSummary({double? rate}) =>
      AppVoice.speakNow(fusedState.summaryText, rate: rate);

  /// Stops any active spoken feedback immediately.
  Future<void> stopSpeaking() => AppVoice.stop();

  /// Toggles optional automatic spoken announcements (disabled by default).
  void toggleVoiceFeedback([bool? enabled]) {
    if (_disposed) return;
    autoAnnounceEnabled = enabled ?? !autoAnnounceEnabled;
    if (!autoAnnounceEnabled) {
      _lastAutoAnnounceKey = null;
      _lastAutoAnnounceAt = null;
      unawaited(AppVoice.stop());
    }
    _safeNotifyListeners();
  }

  void setAnnouncementCooldown(Duration cooldown) {
    if (_disposed) return;
    announcementCooldown = cooldown;
    _safeNotifyListeners();
  }

  void toggleBoundingBoxes([bool? visible]) {
    if (_disposed) return;
    showBoundingBoxes = visible ?? !showBoundingBoxes;
    _safeNotifyListeners();
  }

  void _maybeAutoAnnounce() {
    if (_disposed || !autoAnnounceEnabled) return;
    final hasSignal = counts.totalVisibleEntities > 0 ||
        fusedState.audioResult != null ||
        (fusedState.voiceActivity != null &&
            fusedState.voiceActivity!.status != VoiceActivityStatus.noSpeech);
    if (!hasSignal && _lastAutoAnnounceKey == null) return;

    final key = _buildAutoAnnounceKey();
    if (key == _lastAutoAnnounceKey) return;

    final now = _clock();
    final lastAt = _lastAutoAnnounceAt;
    if (lastAt != null && now.difference(lastAt) < announcementCooldown) {
      return;
    }

    _lastAutoAnnounceKey = key;
    _lastAutoAnnounceAt = now;
    unawaited(AppVoice.speakNow(fusedState.summaryText));
  }

  String _buildAutoAnnounceKey() {
    final sortedAnimals = counts.animalCategoryCounts.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final animalKey = sortedAnimals.map((e) => '${e.key}:${e.value}').join(',');
    final activeAudio = fusedState.audioResult;
    final audioKey = activeAudio == null
        ? 'none'
        : (activeAudio.isUncertain
            ? 'uncertain'
            : activeAudio.topPrediction?.label ?? 'none');
    final vadKey = fusedState.voiceActivity?.status.name ?? 'none';
    return '${mode.name}|p=${counts.visiblePeople}|a=$animalKey|aud=$audioKey|vad=$vadKey';
  }

  Future<void> _teardownAudioSession() async {
    _stopAudioTimers();
    _cancelSoundRadarTimers();
    final wasRecording = _isAudioRecording;
    _isAudioRecording = false;
    _isRadarRecording = false;
    _isAudioAnalyzing = false;
    final activePath = _activeRecordingPath;
    _activeRecordingPath = null;
    if (wasRecording && _capture != null) {
      try {
        final stoppedPath = await _capture!.stop();
        _deleteFileBestEffort(stoppedPath);
      } catch (_) {}
    }
    _deleteFileBestEffort(activePath);
  }

  Future<void> _teardownVisionSession() async {
    _isCameraStreaming = false;
    _inFlightDetection = false;
    _pendingFrameMeta.clear();
    _frameClock.stop();

    await _detectionSubscription?.cancel();
    _detectionSubscription = null;

    final camera = _cameraSession;
    _cameraSession = null;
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

    final detector = _liveDetector;
    _liveDetector = null;
    if (detector != null && !identical(detector, _injectedLiveDetector)) {
      try {
        await detector.dispose();
      } catch (_) {}
    }
  }

  Future<void> _abortActiveLifecycle() async {
    _sessionGeneration++;
    _audioGeneration++;
    _visionGeneration++;
    _radarGeneration++;
    _cancelSoundRadarTimers();
    final wasRadarActive = soundRadarEnabled;
    soundRadarEnabled = false;
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;

    final wasAudioActive = _isAudioRecording ||
        status == BioSenseStatus.recording ||
        status == BioSenseStatus.starting;
    final wasVisionActive = _isCameraStreaming || _cameraSession != null;

    await _teardownAudioSession();
    await _teardownVisionSession();

    _deleteFileBestEffort(snapshotImagePath);
    snapshotImagePath = null;

    if (_disposed) return;
    recordingDuration = Duration.zero;
    if (mode == BioSenseOperatingMode.audioScan) {
      if (wasAudioActive || wasRadarActive) {
        status = BioSenseStatus.idle;
        _safeNotifyListeners();
      }
    } else if (wasVisionActive || wasAudioActive || wasRadarActive) {
      status = BioSenseStatus.paused;
      _safeNotifyListeners();
    }
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      unawaited(_abortActiveLifecycle());
    }
  }

  Future<void> retry() async {
    if (_disposed ||
        status == BioSenseStatus.starting ||
        status == BioSenseStatus.analyzing ||
        _isAudioRecording ||
        _isAudioAnalyzing) {
      return;
    }
    if (mode == BioSenseOperatingMode.snapshot) {
      await captureSnapshot();
    } else {
      await start();
    }
  }

  /// Clears transient detections, audio predictions, and owned temporary files
  /// without tearing down an active live camera stream.
  void clearResults() {
    if (_disposed) return;
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;
    _deleteFileBestEffort(snapshotImagePath);
    snapshotImagePath = null;

    prediction = null;
    featureCount = 0;
    audioResult = null;
    activeRadarAlert = null;
    voiceActivity = null;
    audioDiagnostics = null;
    entities = const [];
    counts = const BioSenseCounts();
    _liveTracker.reset();
    _snapshotTracker.reset();
    _lastAutoAnnounceKey = null;
    _lastAutoAnnounceAt = null;
    errorMessage = null;
    errorCode = null;
    if (!_isCameraStreaming && !_isAudioRecording) {
      status = BioSenseStatus.idle;
    }
    _rebuildFusedState();
    _safeNotifyListeners();
  }

  void reset() {
    if (_disposed) return;
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;
    _deleteFileBestEffort(snapshotImagePath);
    snapshotImagePath = null;

    prediction = null;
    featureCount = 0;
    recordingDuration = Duration.zero;
    audioResult = null;
    activeRadarAlert = null;
    voiceActivity = null;
    audioDiagnostics = null;
    entities = const [];
    counts = const BioSenseCounts();
    _liveTracker.reset();
    _snapshotTracker.reset();
    _lastAutoAnnounceKey = null;
    _lastAutoAnnounceAt = null;
    status = BioSenseStatus.idle;
    errorMessage = null;
    errorCode = null;
    _rebuildFusedState();
    _safeNotifyListeners();
  }

  @visibleForTesting
  void handleLifecycleForTest(AppLifecycleState state) => _onLifecycle(state);

  @override
  void dispose() {
    _disposed = true;
    _sessionGeneration++;
    _audioGeneration++;
    _visionGeneration++;
    _radarGeneration++;
    soundRadarEnabled = false;
    _cancelSoundRadarTimers();
    _stopAudioTimers();
    _audioExpiryTimer?.cancel();
    _audioExpiryTimer = null;
    _lifecycleListener.dispose();

    // Delete active temp audio & snapshot immediately so callers/tests never
    // observe lingering media after dispose().
    final activeAudioPath = _activeRecordingPath;
    _activeRecordingPath = null;
    _deleteFileBestEffort(activeAudioPath);

    final activeSnapshotPath = snapshotImagePath;
    snapshotImagePath = null;
    _deleteFileBestEffort(activeSnapshotPath);

    final capture = _capture;
    final wasAudioRunning =
        _isAudioRecording || status == BioSenseStatus.starting;
    _isAudioRecording = false;
    _isCameraStreaming = false;
    _pendingFrameMeta.clear();
    _frameClock.stop();

    final sub = _detectionSubscription;
    _detectionSubscription = null;
    final camera = _cameraSession;
    _cameraSession = null;
    final detector = _liveDetector;
    _liveDetector = null;
    final poseInitialized = _poseInitialized;

    unawaited(() async {
      await sub?.cancel();
      if (camera != null) {
        try {
          if (camera.isStreamingImages) await camera.stopImageStream();
        } catch (_) {}
        try {
          await camera.dispose();
        } catch (_) {}
      }
      if (detector != null && !identical(detector, _injectedLiveDetector)) {
        try {
          await detector.dispose();
        } catch (_) {}
      }
      if (poseInitialized) {
        try {
          await _poseEstimator.dispose();
        } catch (_) {}
      }
      if (_yamnetClassifier != null) {
        try {
          await _yamnetClassifier!.dispose();
        } catch (_) {}
      }
      if (_ownsAlertService) {
        try {
          await _alertService.dispose();
        } catch (_) {}
      }
      if (capture != null) {
        if (wasAudioRunning) {
          try {
            final stoppedPath = await capture.stop();
            _deleteFileBestEffort(stoppedPath);
          } catch (_) {}
          _deleteFileBestEffort(activeAudioPath);
        }
        try {
          await capture.dispose();
        } catch (_) {}
      }
    }());

    super.dispose();
  }
}
