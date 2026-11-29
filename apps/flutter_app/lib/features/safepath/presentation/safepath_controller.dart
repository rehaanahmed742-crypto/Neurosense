import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/accessibility/voice_feedback.dart';
import '../../mindpicture/data/object_detection.dart';
import '../data/midas_depth_estimator.dart';
import '../data/vision_service.dart';
import '../data/obstacle_alert_service.dart';
import '../domain/depth_estimator.dart';

export '../data/obstacle_alert_service.dart';

enum SafePathStatus { idle, initializing, ready, scanning, result, error, unsupported }

class SafePathController extends ChangeNotifier {
  SafePathController({
    DepthEstimator? estimator,
    ImageCapture? capture,
    ObstacleAlertService? alertService,
    ObjectDetectorService? obstacleDetector,
    SafePathVisionService? visionService,
    bool? autoStartScan,
    Duration operationTimeout = const Duration(seconds: 15),
    Duration intervalCooldown = const Duration(milliseconds: 2200),
    DateTime Function()? clock,
  })  : _estimator = estimator ?? MethodChannelDepthEstimator(),
        _capture = capture ?? CameraImageCapture(),
        _alertService = alertService ?? MethodChannelObstacleAlertService(),
        _usesCustomDeps = estimator != null ||
            capture != null ||
            alertService != null ||
            obstacleDetector != null,
        _obstacleDetector = obstacleDetector ??
            ((estimator != null ||
                    capture != null ||
                    alertService != null)
                ? null
                : MediaPipeObjectDetectorService()),
        _visionService = visionService ?? SafePathVisionService(),
        _autoStartScanOverride = autoStartScan,
        _operationTimeout = operationTimeout,
        _intervalCooldown = intervalCooldown,
        _clock = clock ?? DateTime.now {
    try {
      _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    } catch (_) {
      // Allow constructing without WidgetsBinding in headless unit tests.
    }
  }

  static const double strongAlertThreshold = 0.78;
  static const Duration voiceAlertCooldown = Duration(milliseconds: 3200);

  final DepthEstimator _estimator;
  final ImageCapture _capture;
  final ObstacleAlertService _alertService;
  final ObjectDetectorService? _obstacleDetector;
  SafePathVisionService _visionService;
  final bool _usesCustomDeps;
  final bool? _autoStartScanOverride;
  final Duration _operationTimeout;
  final Duration _intervalCooldown;
  final DateTime Function() _clock;
  AppLifecycleListener? _lifecycleListener;

  SafePathStatus status = SafePathStatus.idle;
  String? errorMessage;
  String? errorCode;
  String? imagePath;
  DepthEstimationResult? latestResult;
  List<DetectedObject> latestObstacles = const [];
  int latestImageWidth = 0;
  bool intervalScanEnabled = false;
  bool hapticAlertEnabled = true;
  bool soundAlertEnabled = true;

  /// Computer-vision scene description / document reading (online, draft only).
  SceneDescription? lastSceneDescription;
  String? lastBookText;
  bool visionBusy = false;
  String visionStatus = 'idle';

  bool _disposed = false;
  bool _isInitialized = false;
  bool _estimatorInitialized = false;
  bool _ownsCurrentImage = false;
  int _generation = 0;
  Timer? _activeTimer;
  Timer? _intervalTimer;
  DateTime? _lastHapticAt;
  DateTime? _lastSoundAt;
  DateTime? _lastDropoffVoiceAt;

  Object? get previewController => _capture.previewController;
  bool get hasResult => latestResult != null && status == SafePathStatus.result;

  bool get _shouldAutoStart =>
      _autoStartScanOverride ??
      (!_usesCustomDeps &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android);

  String? get obstacleSummaryText {
    if (latestObstacles.isEmpty) return null;
    final names = latestObstacles
        .take(3)
        .map((o) => formatObstacleLabel(o, latestImageWidth))
        .join(', ');
    return 'Obstacles detected: $names';
  }

  static String formatObstacleLabel(DetectedObject obj, int imageWidth) {
    final pos = obj.horizontalPosition(imageWidth);
    if (pos == 'unknown') return obj.label;
    final shortPos = pos
        .replaceAll(' side of the image', '')
        .replaceAll(' of the image', '');
    return '${obj.label} ($shortPos)';
  }

  Future<void> initialize() async {
    if (_disposed) return;
    if (status == SafePathStatus.initializing || status == SafePathStatus.scanning) return;
    if (_isInitialized && (status == SafePathStatus.ready || status == SafePathStatus.result)) {
      return;
    }

    if (!_usesCustomDeps && (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
      status = SafePathStatus.unsupported;
      errorMessage = 'Live camera MiDaS depth awareness requires Android hardware.';
      notifyListeners();
      return;
    }

    final generation = ++_generation;
    _isInitialized = false;
    _estimatorInitialized = false;
    status = SafePathStatus.initializing;
    errorMessage = null;
    errorCode = null;
    notifyListeners();

    try {
      await _withTimeout(_estimator.initialize(), generation);
      if (_disposed || generation != _generation) {
        await _safeDisposeResources();
        return;
      }
      _estimatorInitialized = true;

      await _withTimeout(_capture.initialize(), generation);
      if (_disposed || generation != _generation) {
        await _safeDisposeResources();
        _estimatorInitialized = false;
        return;
      }

      if (_obstacleDetector != null) {
        try {
          await _obstacleDetector.initialize();
        } catch (_) {
          // Optional obstacle identification never blocks relative depth.
        }
        if (_disposed || generation != _generation) {
          await _safeDisposeResources();
          _estimatorInitialized = false;
          return;
        }
      }

      _isInitialized = true;
      status = SafePathStatus.ready;
    } catch (error) {
      await _safeDisposeResources();
      _isInitialized = false;
      _estimatorInitialized = false;
      if (_disposed || generation != _generation) return;
      _setError(error);
    }

    if (!_disposed && generation == _generation) {
      if (_isInitialized && _shouldAutoStart) {
        hapticAlertEnabled = true;
        soundAlertEnabled = true;
        _startIntervalTimer();
        notifyListeners();
        await scanSurroundings(fromInterval: true);
        return;
      }
      notifyListeners();
    }
  }

  Future<void> scanSurroundings({bool fromInterval = false}) async {
    if (_disposed) return;
    if (status != SafePathStatus.ready && status != SafePathStatus.result) return;

    final generation = ++_generation;
    status = SafePathStatus.scanning;
    errorMessage = null;
    errorCode = null;
    notifyListeners();

    String? capturedPath;
    try {
      final path = await _withTimeout(_capture.capture(), generation);
      capturedPath = path;
      if (_disposed || generation != _generation) {
        _deleteTempFile(capturedPath);
        return;
      }
      final result = await _withTimeout(_estimator.estimateFile(path), generation);
      if (_disposed || generation != _generation) {
        _deleteTempFile(capturedPath);
        return;
      }

      var detected = const <DetectedObject>[];
      var detWidth = 0;
      if (_obstacleDetector != null) {
        try {
          final detection = await _obstacleDetector.detect(path);
          if (_disposed || generation != _generation) {
            _deleteTempFile(capturedPath);
            return;
          }
          detWidth = detection.imageWidth;
          final filtered = detection.objects.where((o) => o.score >= 0.35).toList()
            ..sort((a, b) => b.score.compareTo(a.score));
          detected = List<DetectedObject>.unmodifiable(filtered.take(3));
        } catch (_) {
          // Optional obstacle identification never blocks relative depth scans.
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

      latestResult = result;
      latestObstacles = detected;
      latestImageWidth = detWidth;
      status = SafePathStatus.result;

      _maybeEmitAlerts(result, fromInterval: fromInterval);
    } catch (error) {
      _deleteTempFile(capturedPath);
      intervalScanEnabled = false;
      _intervalTimer?.cancel();
      _intervalTimer = null;
      if (_disposed || generation != _generation) return;
      _setError(error);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  void _startIntervalTimer() {
    intervalScanEnabled = true;
    _intervalTimer?.cancel();
    _intervalTimer = Timer.periodic(_intervalCooldown, (_) {
      if (!_disposed &&
          intervalScanEnabled &&
          (status == SafePathStatus.ready || status == SafePathStatus.result)) {
        unawaited(scanSurroundings(fromInterval: true));
      }
    });
  }

  void setIntervalScan(bool enabled) {
    if (_disposed) return;
    intervalScanEnabled = enabled;
    _intervalTimer?.cancel();
    _intervalTimer = null;
    if (enabled && (status == SafePathStatus.ready || status == SafePathStatus.result)) {
      _startIntervalTimer();
    }
    notifyListeners();
  }

  void setHapticAlert(bool enabled) {
    if (_disposed) return;
    hapticAlertEnabled = enabled;
    notifyListeners();
  }

  void setSoundAlert(bool enabled) {
    if (_disposed) return;
    soundAlertEnabled = enabled;
    notifyListeners();
  }

  void clear() {
    if (_disposed) return;
    if (status == SafePathStatus.scanning || status == SafePathStatus.initializing) return;
    _generation++;
    _cancelActiveTimer();
    intervalScanEnabled = false;
    _intervalTimer?.cancel();
    _intervalTimer = null;
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    imagePath = null;
    latestResult = null;
    latestObstacles = const [];
    latestImageWidth = 0;
    errorMessage = null;
    errorCode = null;
    status = _isInitialized ? SafePathStatus.ready : SafePathStatus.idle;
    notifyListeners();
  }

  String voiceSummary() {
    final res = latestResult;
    if (res == null) {
      return 'No depth scan captured yet. SafePath provides relative depth cues only.';
    }
    final base = res.accessibleSummary();
    final obstacles = obstacleSummaryText;
    if (obstacles == null) return base;
    return '$obstacles. $base';
  }

  void setVisionConnection({required String baseUrl, required String token}) {
    if (_disposed) return;
    _visionService.dispose();
    _visionService = SafePathVisionService(baseUrl: baseUrl, token: token);
    notifyListeners();
  }

  Future<Uint8List> _currentFrameBytes() async {
    if (imagePath == null) {
      await scanSurroundings();
    }
    final path = imagePath;
    if (path == null) throw StateError('No camera frame available yet.');
    return File(path).readAsBytes();
  }

  /// "Describe everything around me" — calls the multimodal vision endpoint
  /// and speaks a draft description; hazards trigger a strong haptic/tone and
  /// an explicit "Danger ahead" warning.
  Future<void> describeSurroundings({String hint = ''}) async {
    if (_disposed || visionBusy) return;
    visionBusy = true;
    visionStatus = 'analyzing';
    notifyListeners();
    try {
      final bytes = await _currentFrameBytes();
      final description = await _visionService.describe([bytes], hint: hint);
      lastSceneDescription = description;
      if (!description.isSafe || description.hazards.isNotEmpty) {
        visionStatus = 'danger';
        if (hapticAlertEnabled) unawaited(_alertService.vibrate('high'));
        if (soundAlertEnabled) unawaited(_alertService.playTone('high'));
        final hazards = description.hazards.take(3).join(', ');
        await AppVoice.speakNow(
          hazards.isEmpty
              ? 'Danger ahead. ${description.description}'
              : 'Danger ahead: $hazards. ${description.description}',
        );
      } else {
        visionStatus = 'ready';
        await AppVoice.speakNow('Around you: ${description.description}');
      }
    } catch (_) {
      visionStatus = 'error';
      await AppVoice.speakNow('Vision description unavailable. Use your mobility aid.');
    } finally {
      visionBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// "Read what is written in this book" — reads ALL visible text aloud.
  Future<void> readBookText() async {
    if (_disposed || visionBusy) return;
    visionBusy = true;
    visionStatus = 'reading';
    notifyListeners();
    try {
      final bytes = await _currentFrameBytes();
      final text = await _visionService.read(bytes);
      lastBookText = text.trim();
      visionStatus = 'ready';
      if (lastBookText!.isEmpty) {
        await AppVoice.speakNow('No readable text found in this image.');
      } else {
        await AppVoice.speakNow('Reading. $lastBookText');
      }
    } catch (_) {
      visionStatus = 'error';
      await AppVoice.speakNow('Book reading unavailable. Use your mobility aid.');
    } finally {
      visionBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _maybeEmitAlerts(DepthEstimationResult result, {required bool fromInterval}) {
    final summary = result.zoneSummary;
    final now = _clock();

    // Stairs / drop-offs: strong haptic + tone + explicit spoken warning.
    // MiDaS is relative only, so the wording never claims measured metres.
    if (result.dropoff.hasDropoff && result.dropoff.severity >= 0.30) {
      if (hapticAlertEnabled) {
        // Two strong pulses back to back for a "huge" tactile warning.
        unawaited(_alertService.vibrate('high'));
        unawaited(_alertService.vibrate('high'));
      }
      if (soundAlertEnabled) {
        unawaited(_alertService.playTone('high'));
      }
      if (_lastDropoffVoiceAt == null ||
          now.difference(_lastDropoffVoiceAt!) >= voiceAlertCooldown) {
        _lastDropoffVoiceAt = now;
        unawaited(AppVoice.speakNow('Stairs. Deep after. Use your cane.'));
      }
      return;
    }

    if (result.isUncertain || summary.dominantZone == DepthZone.clear) {
      return;
    }

    final peak = math.max(
      summary.leftP90,
      math.max(summary.centerP90, summary.rightP90),
    );
    final urgency = peak >= strongAlertThreshold ? 'high' : 'medium';

    if (hapticAlertEnabled &&
        (_lastHapticAt == null || now.difference(_lastHapticAt!) >= _intervalCooldown)) {
      _lastHapticAt = now;
      unawaited(_alertService.vibrate(urgency));
    }

    if (soundAlertEnabled &&
        (_lastSoundAt == null || now.difference(_lastSoundAt!) >= _intervalCooldown)) {
      _lastSoundAt = now;
      unawaited(_alertService.playTone(urgency));
    }

    final primaryObstacle = latestObstacles.isNotEmpty ? latestObstacles.first.label : 'depth';
    unawaited(
      AppVoice.announce(
        voiceSummary(),
        announceKey: 'safepath_${summary.dominantZone.name}_$primaryObstacle',
        cooldown: voiceAlertCooldown,
      ),
    );
  }

  Future<T> _withTimeout<T>(Future<T> future, int generation) {
    _cancelActiveTimer();
    final completer = Completer<T>();
    final timer = Timer(_operationTimeout, () {
      if (_activeTimer == null) return;
      _activeTimer = null;
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Depth scan timed out.', _operationTimeout),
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

  void _setError(Object error) {
    status = SafePathStatus.error;
    if (error is TimeoutException) {
      errorCode = 'timeout';
      errorMessage = 'Depth estimation timed out. Please try again.';
    } else if (error is CameraPermissionException ||
        '$error'.toLowerCase().contains('permission')) {
      errorCode = 'permission';
      errorMessage = 'Camera permission was denied. Allow camera access in system settings to use SafePath.';
    } else if (error is UnsupportedError) {
      status = SafePathStatus.unsupported;
      errorCode = 'unsupported';
      errorMessage = error.message ?? 'Depth estimation is unsupported on this platform.';
    } else {
      errorCode = 'general';
      errorMessage = 'Depth scan failed: $error';
    }
  }

  void _deleteTempFile(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<void> _safeDisposeResources() async {
    await Future.wait([
      () async {
        try {
          await _estimator.dispose();
        } catch (_) {}
      }(),
      () async {
        try {
          await _capture.dispose();
        } catch (_) {}
      }(),
      if (_obstacleDetector != null)
        () async {
          try {
            await _obstacleDetector.dispose();
          } catch (_) {}
        }(),
      () async {
        try {
          await _alertService.dispose();
        } catch (_) {}
      }(),
    ]);
  }

  @visibleForTesting
  void handleLifecycleChange(AppLifecycleState state) => _onLifecycle(state);

  void _onLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      intervalScanEnabled = false;
      _intervalTimer?.cancel();
      _intervalTimer = null;
      if (!_isInitialized &&
          !_estimatorInitialized &&
          status != SafePathStatus.initializing &&
          status != SafePathStatus.scanning) {
        return;
      }
      _generation++;
      _cancelActiveTimer();
      _isInitialized = false;
      _estimatorInitialized = false;
      latestObstacles = const [];
      latestImageWidth = 0;
      errorMessage = null;
      errorCode = null;
      status = SafePathStatus.idle;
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
    _intervalTimer?.cancel();
    _intervalTimer = null;
    _isInitialized = false;
    _estimatorInitialized = false;
    _lifecycleListener?.dispose();
    _visionService.dispose();
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    imagePath = null;
    unawaited(_safeDisposeResources());
    super.dispose();
  }
}
