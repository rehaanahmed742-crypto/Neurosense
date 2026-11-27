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
import '../data/camera_frame_conversion.dart';
import '../domain/landmark_features.dart';
import 'preview_transform.dart';

enum GestureMindStatus { idle, starting, running, stopping, error, unsupported }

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

/// Owns the camera pipeline and runs gesture inference off-screen.
///
/// Frames are dropped by the MediaPipe live stream when inference cannot keep
/// up; we never queue frames ourselves.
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
  })  : _engine = engine,
        _engineLoader = engineLoader,
        _enumerateCameras = cameraEnumerator ?? availableCameras,
        _cameraPermission = cameraPermission ?? _defaultCameraPermission,
        _cameraFactory = cameraFactory ?? _defaultCameraFactory,
        _landmarkerFactory = landmarkerFactory ?? _defaultLandmarkerFactory,
        _now = clock ?? DateTime.now {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  static const Set<String> negativeLabels = {'no_gesture'};
  static const int _maxFrameMetadataEntries = 32;
  static const Duration _feedbackCooldown = Duration(milliseconds: 1500);

  late final AppLifecycleListener _lifecycleListener;

  final MlpEngine? _engine;
  final Future<MlpEngine> Function()? _engineLoader;
  final Future<List<CameraDescription>> Function() _enumerateCameras;
  final Future<bool> Function() _cameraPermission;
  final GestureCameraSession Function(CameraDescription description) _cameraFactory;
  final Future<HandLandmarkerSession> Function() _landmarkerFactory;
  final DateTime Function() _now;

  double confidenceThreshold;
  GestureMindStatus status = GestureMindStatus.idle;
  String? errorMessage;
  String? errorCode;

  /// Incremented whenever a new capture session begins or ends. Async init or
  /// result callbacks from an older session are ignored and cleaned up.
  int _generation = 0;

  /// Incremented when hand state clears (empty/two-hand/invalid) or a new
  /// frame is dispatched so stale async classifications cannot overwrite cleared state.
  int _inferenceGeneration = 0;

  bool _disposed = false;
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  GestureCameraSession? _camera;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool get canSwitchCamera => _cameras.length > 1;
  HandLandmarkerSession? _landmarker;
  StreamSubscription<HandLandmarkerResult>? _results;
  Stopwatch _clock = Stopwatch();
  int _lastTimestamp = -1;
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

  /// The delivered frame's size in pixels, before any rotation/uprighting.
  Size? frameSize;

  /// Clockwise rotation, in degrees, that stands the delivered frame upright.
  int frameRotation = 0;

  /// Whether x is reflected for the front-facing preview.
  bool frameMirrored = false;

  CameraController? get camera => _camera?.controller;
  bool get isRunning => status == GestureMindStatus.running;

  static const _thresholds = [0.5, 0.6, 0.7, 0.8];

  static Future<bool> _defaultCameraPermission() async =>
      (await Permission.camera.request()).isGranted;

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
        numHands: 2, // Detect both, then reject two-hand frames ourselves.
        runningMode: RunningMode.liveStream,
        delegate: Delegate.cpu,
      ),
    );
    return _RealHandLandmarkerSession(landmarker);
  }

  void _safeNotifyListeners() {
    if (!_disposed) notifyListeners();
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
    final sessionGen = ++_generation;
    _inferenceGeneration++;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _lastFeedbackAt = null;
    _frameMetadata.clear();
    handCount = 0;
    rejectedTwoHands = 0;
    rejectedFrames = 0;
    prediction = null;
    overlayLandmarks = null;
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

    GestureCameraSession? createdCamera;
    HandLandmarkerSession? createdLandmarker;
    try {
      final permissionGranted = await _cameraPermission();
      if (_disposed || sessionGen != _generation) return;
      if (!permissionGranted) {
        status = GestureMindStatus.error;
        errorCode = 'permission';
        errorMessage =
            'Camera permission was denied. Allow camera access in system settings to use GestureMind.';
        _safeNotifyListeners();
        return;
      }

      final cameras = await _enumerateCameras();
      if (_disposed || sessionGen != _generation) return;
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

      // Preload the MLP manifest in parallel with camera initialization and
      // HandLandmarker creation so first-hand inference has no extra latency.
      // Start all three futures right before Future.wait so every error is
      // handled cleanly by the try/catch below.
      final engineFuture = (_engineCache ??= _loadEngine()).then((engine) {
        _loadedEngine = engine;
        return engine;
      });
      final camera = _cameraFactory(selected);
      createdCamera = camera;
      final landmarkerFuture = _landmarkerFactory().then((landmarker) {
        createdLandmarker = landmarker;
        return landmarker;
      });

      await Future.wait<void>([
        camera.initialize(),
        landmarkerFuture,
        engineFuture,
      ]);

      if (_disposed || sessionGen != _generation) {
        await _disposeInitArtifacts(createdCamera, createdLandmarker);
        return;
      }

      _camera = camera;
      createdCamera = null;
      _landmarker = createdLandmarker;
      createdLandmarker = null;
      _results = _landmarker!.results.listen(_onResult, onError: _onResultError);

      _clock = Stopwatch()..start();
      _lastTimestamp = -1;
      _setInitialFrameMetrics(selected, camera.deviceOrientation);
      await camera.startImageStream(_onFrame);

      if (_disposed || sessionGen != _generation) {
        await _releaseResources();
        return;
      }

      _cameraStarted = true;
      status = GestureMindStatus.running;
      _safeNotifyListeners();
    } catch (error) {
      await _disposeInitArtifacts(createdCamera, createdLandmarker);
      await _releaseResources();
      if (_disposed || sessionGen != _generation) return;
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
    _lastTimestamp = timestamp;

    try {
      // Convert synchronously inside try/catch so invalid frames or unsupported
      // formats increment rejectedFrames instead of crashing the liveStream.
      final visionImage = visionImageFromCameraImage(image);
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
      landmarker.detectAsync(
        visionImage,
        timestampMilliseconds: timestamp,
        rotationDegrees: rotation,
      );
    } catch (_) {
      _frameMetadata.remove(timestamp);
      rejectedFrames++; // Drop this frame; the stream keeps running.
    }
  }

  void _notifyThrottled() {
    if (_disposed) return;
    final now = _now();
    if (now.difference(_lastUiUpdate) >= const Duration(milliseconds: 100)) {
      _lastUiUpdate = now;
      _safeNotifyListeners();
    }
  }

  void _onResult(HandLandmarkerResult result) {
    if (_disposed || status != GestureMindStatus.running) return;

    final ts = result.timestampMilliseconds;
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

    final hands = result.handLandmarks;
    handCount = hands.length;
    if (hands.length > 1) {
      _inferenceGeneration++;
      _lastFeatures = null;
      rejectedTwoHands++;
      prediction = null;
      overlayLandmarks = null;
      _notifyThrottled();
      return;
    }
    if (hands.isEmpty) {
      _inferenceGeneration++;
      _lastFeatures = null;
      _lastFeedbackLabel = null;
      prediction = null;
      overlayLandmarks = null;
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
      rejectedFrames++;
      _notifyThrottled();
      return;
    }

    overlayLandmarks = hand;
    _lastFeatures = features;
    final sessionGen = _generation;
    final inferenceGen = ++_inferenceGeneration;

    final loaded = _loadedEngine;
    if (loaded != null) {
      _applyPrediction(loaded, features);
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
      _generation++;
      _engineCache = null;
      _loadedEngine = null;
      _frameMetadata.clear();
      _lastFeatures = null;
      handCount = 0;
      prediction = null;
      overlayLandmarks = null;
      status = GestureMindStatus.error;
      errorCode = 'model';
      errorMessage = 'Inference failed: $error';
      _safeNotifyListeners();
      unawaited(_releaseResources());
    });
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
    _notifyThrottled();
  }

  void _onResultError(Object error) {
    if (_disposed || status != GestureMindStatus.running) return;
    _generation++;
    _inferenceGeneration++;
    _frameMetadata.clear();
    _lastFeatures = null;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    status = GestureMindStatus.error;
    errorCode = 'detector';
    errorMessage = 'Hand detection failed: $error';
    _safeNotifyListeners();
    unawaited(_releaseResources());
  }

  /// Switches between the front and back cameras while inference continues.
  Future<void> switchCamera() async {
    if (_disposed || !canSwitchCamera || status != GestureMindStatus.running) return;
    final sessionGen = ++_generation;
    _inferenceGeneration++;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _frameMetadata.clear();
    frameRotation = 0;
    frameMirrored = false;
    frameSize = null;
    overlayLandmarks = null;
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
    if (_disposed || sessionGen != _generation) return;

    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    final selected = _cameras[_cameraIndex];
    GestureCameraSession? nextCamera;
    try {
      final camera = _cameraFactory(selected);
      nextCamera = camera;
      await camera.initialize();
      if (_disposed || sessionGen != _generation) {
        await _disposeInitArtifacts(camera, null);
        return;
      }
      _setInitialFrameMetrics(selected, camera.deviceOrientation);
      await camera.startImageStream(_onFrame);
      if (_disposed || sessionGen != _generation) {
        await _disposeInitArtifacts(camera, null);
        return;
      }
      _camera = camera;
      _cameraStarted = true;
      _safeNotifyListeners();
    } catch (error) {
      await _disposeInitArtifacts(nextCamera, null);
      if (_disposed || sessionGen != _generation) return;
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
    final engine = _loadedEngine;
    if (features != null && engine != null) {
      prediction = engine.classify(
        features,
        threshold: confidenceThreshold,
        negativeLabels: negativeLabels,
      );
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
    _generation++;
    _inferenceGeneration++;
    _lastFeatures = null;
    _lastFeedbackLabel = null;
    _frameMetadata.clear();
    _safeNotifyListeners();
    await _releaseResources();
    unawaited(AppVoice.stop());
    if (_disposed) return;
    status = GestureMindStatus.idle;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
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
    _generation++;
    _inferenceGeneration++;
    _frameMetadata.clear();
    _lifecycleListener.dispose();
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

  Future<MlpEngine>? _engineCache;
  MlpEngine? _loadedEngine;
}
