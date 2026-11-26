import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Owns the camera pipeline and runs gesture inference off-screen.
///
/// Frames are dropped by the MediaPipe live stream when inference cannot keep
/// up; we never queue frames ourselves.
class GestureMindController extends ChangeNotifier {
  GestureMindController({
    MlpEngine? engine,
    Future<List<CameraDescription>> Function()? cameraEnumerator,
    this.confidenceThreshold = 0.6,
  })  : _engine = engine,
        _enumerateCameras = cameraEnumerator ?? availableCameras {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  late final AppLifecycleListener _lifecycleListener;

  final MlpEngine? _engine;
  final Future<List<CameraDescription>> Function() _enumerateCameras;

  double confidenceThreshold;
  GestureMindStatus status = GestureMindStatus.idle;
  String? errorMessage;
  String? errorCode;

  /// Incremented whenever a new capture session begins or ends. Async result
  /// callbacks from an older session are ignored.
  int _generation = 0;
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  CameraController? _camera;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool get canSwitchCamera => _cameras.length > 1;
  HandLandmarker? _landmarker;
  StreamSubscription<HandLandmarkerResult>? _results;
  Stopwatch _clock = Stopwatch();
  int _lastTimestamp = -1;
  bool _cameraStarted = false;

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

  CameraController? get camera => _camera;
  bool get isRunning => status == GestureMindStatus.running;

  static const _thresholds = [0.5, 0.6, 0.7, 0.8];

  Future<MlpEngine> _loadEngine() async {
    final injected = _engine;
    if (injected != null) return injected;
    final source = await rootBundle.loadString('assets/models/hagridv2-singlehand-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  Future<void> start() async {
    if (status == GestureMindStatus.starting || status == GestureMindStatus.running) return;
    status = GestureMindStatus.starting;
    errorMessage = null;
    errorCode = null;
    _generation++;
    handCount = 0;
    rejectedTwoHands = 0;
    rejectedFrames = 0;
    prediction = null;
    overlayLandmarks = null;
    notifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      status = GestureMindStatus.unsupported;
      errorMessage = 'GestureMind live recognition is only verified on Android in this build.';
      notifyListeners();
      return;
    }

    try {
      final permission = await Permission.camera.request();
      if (!permission.isGranted) {
        status = GestureMindStatus.error;
        errorCode = 'permission';
        errorMessage = 'Camera permission was denied. Allow camera access in system settings to use GestureMind.';
        notifyListeners();
        return;
      }

      final cameras = await _enumerateCameras();
      if (cameras.isEmpty) {
        status = GestureMindStatus.error;
        errorCode = 'camera';
        errorMessage = 'No camera was found on this device.';
        notifyListeners();
        return;
      }
      _cameras = cameras;
      _cameraIndex = cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (_cameraIndex < 0) _cameraIndex = 0;
      final selected = cameras[_cameraIndex];

      final camera = CameraController(
        selected,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      await camera.initialize();
      _camera = camera;

      final bytes = await rootBundle.load('assets/mediapipe/hand_landmarker.task');
      _landmarker = await HandLandmarker.create(
        HandLandmarkerOptions(
          modelBytes: bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          numHands: 2, // Detect both, then reject two-hand frames ourselves.
          runningMode: RunningMode.liveStream,
          delegate: Delegate.cpu,
        ),
      );
      _results = _landmarker!.results.listen(_onResult, onError: _onResultError);

      _clock = Stopwatch()..start();
      _lastTimestamp = -1;
      await camera.startImageStream(_onFrame);
      _cameraStarted = true;
      status = GestureMindStatus.running;
      notifyListeners();
    } catch (error) {
      await _releaseResources();
      status = GestureMindStatus.error;
      errorCode = 'camera';
      errorMessage = 'Could not start the camera pipeline: $error';
      notifyListeners();
    }
  }

  void _onFrame(CameraImage image) {
    final landmarker = _landmarker;
    if (landmarker == null || _camera == null) return;
    if (status != GestureMindStatus.running) return;

    final sensorOrientation = _camera!.description.sensorOrientation;
    final isFront = _camera!.description.lensDirection == CameraLensDirection.front;
    final rotation = uprightRotationDegrees(
      sensorOrientation: sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: _camera!.value.deviceOrientation,
    );
    frameSize = Size(image.width.toDouble(), image.height.toDouble());
    frameRotation = rotation;
    frameMirrored = previewIsMirrored(isFrontCamera: isFront);

    var timestamp = _clock.elapsedMilliseconds;
    if (timestamp <= _lastTimestamp) timestamp = _lastTimestamp + 1;
    _lastTimestamp = timestamp;

    try {
      landmarker.detectAsync(
        VisionImage.deferred(() => visionImageFromCameraImage(image)),
        timestampMilliseconds: timestamp,
        rotationDegrees: rotation,
      );
    } catch (_) {
      rejectedFrames++; // Drop this frame; the stream keeps running.
    }
  }

  void _notifyThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastUiUpdate) >= const Duration(milliseconds: 100)) {
      _lastUiUpdate = now;
      notifyListeners();
    }
  }

  void _onResult(HandLandmarkerResult result) {
    if (status != GestureMindStatus.running) return;
    final hands = result.handLandmarks;
    handCount = hands.length;
    if (hands.length > 1) {
      rejectedTwoHands++;
      prediction = null;
      overlayLandmarks = null;
      _notifyThrottled();
      return;
    }
    if (hands.isEmpty) {
      prediction = null;
      overlayLandmarks = null;
      _notifyThrottled();
      return;
    }

    overlayLandmarks = hands.first;
    final features = flattenHandLandmarks(hands.first);
    if (features == null) {
      prediction = null;
      _notifyThrottled();
      return;
    }
    final generation = _generation;
    _engineCache ??= _loadEngine();
    _engineCache!.then((engine) {
      if (generation != _generation || status != GestureMindStatus.running) return;
      prediction = engine.classify(features, threshold: confidenceThreshold);
      AppFeedback.light();
      final result = prediction!;
      AppVoice.announce(
        result.unknown ? 'Unknown gesture' : 'Gesture ${result.label}',
      );
      _notifyThrottled();
    }).catchError((Object error) {
      if (generation != _generation) return;
      errorCode = 'model';
      errorMessage = 'Inference failed: $error';
      notifyListeners();
    });
  }

  void _onResultError(Object error) {
    if (status != GestureMindStatus.running) return;
    status = GestureMindStatus.error;
    errorCode = 'detector';
    errorMessage = 'Hand detection failed: $error';
    unawaited(stop());
  }

  /// Switches between the front and back cameras while inference continues.
  Future<void> switchCamera() async {
    if (!canSwitchCamera || status != GestureMindStatus.running) return;
    _generation++;
    final old = _camera;
    _camera = null;
    _cameraStarted = false;
    try {
      if (old != null && old.value.isStreamingImages) {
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
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    final selected = _cameras[_cameraIndex];
    try {
      final camera = CameraController(
        selected,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      await camera.initialize();
      _camera = camera;
      await camera.startImageStream(_onFrame);
      _cameraStarted = true;
      frameSize = null;
      overlayLandmarks = null;
      prediction = null;
      handCount = 0;
      notifyListeners();
    } catch (error) {
      status = GestureMindStatus.error;
      errorMessage = 'Could not switch camera: $error';
      notifyListeners();
    }
  }

  void cycleConfidenceThreshold() {
    final index = _thresholds.indexOf(confidenceThreshold);
    confidenceThreshold = _thresholds[(index + 1) % _thresholds.length];
    notifyListeners();
  }

  Future<void> stop() async {
    if (status == GestureMindStatus.idle || status == GestureMindStatus.stopping) return;
    status = GestureMindStatus.stopping;
    _generation++;
    notifyListeners();
    await _releaseResources();
    status = GestureMindStatus.idle;
    handCount = 0;
    prediction = null;
    overlayLandmarks = null;
    notifyListeners();
  }

  Future<void> _releaseResources() async {
    await _results?.cancel();
    _results = null;
    final camera = _camera;
    _camera = null;
    if (camera != null) {
      try {
        if (_cameraStarted && camera.value.isStreamingImages) {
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
    try {
      await _landmarker?.dispose();
    } catch (_) {
      // Task may never have been opened.
    }
    _landmarker = null;
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      // Never keep a camera stream or MediaPipe task alive in the background.
      // The user must explicitly start assistance again on return.
      if (status == GestureMindStatus.running || status == GestureMindStatus.starting) {
        unawaited(stop());
      }
    }
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    unawaited(_releaseResources());
    super.dispose();
  }

  Future<MlpEngine>? _engineCache;
}
