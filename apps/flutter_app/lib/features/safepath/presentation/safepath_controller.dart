import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../mindpicture/data/object_detection.dart';
import '../data/midas_depth_estimator.dart';
import '../domain/depth_estimator.dart';

enum SafePathStatus { idle, initializing, ready, scanning, result, error, unsupported }

class SafePathController extends ChangeNotifier {
  SafePathController({
    DepthEstimator? estimator,
    ImageCapture? capture,
    Duration operationTimeout = const Duration(seconds: 15),
    Duration intervalCooldown = const Duration(milliseconds: 2800),
    DateTime Function()? clock,
  })  : _estimator = estimator ?? MethodChannelDepthEstimator(),
        _capture = capture ?? CameraImageCapture(),
        _usesCustomDeps = estimator != null || capture != null,
        _operationTimeout = operationTimeout,
        _intervalCooldown = intervalCooldown,
        _clock = clock ?? DateTime.now {
    try {
      _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    } catch (_) {
      // Allow constructing without WidgetsBinding in headless unit tests.
    }
  }

  final DepthEstimator _estimator;
  final ImageCapture _capture;
  final bool _usesCustomDeps;
  final Duration _operationTimeout;
  final Duration _intervalCooldown;
  final DateTime Function() _clock;
  AppLifecycleListener? _lifecycleListener;

  SafePathStatus status = SafePathStatus.idle;
  String? errorMessage;
  String? errorCode;
  String? imagePath;
  DepthEstimationResult? latestResult;
  bool intervalScanEnabled = false;
  bool hapticAlertEnabled = false;

  bool _disposed = false;
  bool _isInitialized = false;
  bool _estimatorInitialized = false;
  bool _ownsCurrentImage = false;
  int _generation = 0;
  Timer? _activeTimer;
  Timer? _intervalTimer;
  DateTime? _lastHapticAt;

  Object? get previewController => _capture.previewController;
  bool get hasResult => latestResult != null && status == SafePathStatus.result;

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

      final previousPath = imagePath;
      final wasOwned = _ownsCurrentImage;
      imagePath = capturedPath;
      _ownsCurrentImage = true;
      capturedPath = null;
      if (wasOwned && previousPath != null && previousPath != imagePath) {
        _deleteTempFile(previousPath);
      }

      latestResult = result;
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

  void setIntervalScan(bool enabled) {
    if (_disposed) return;
    intervalScanEnabled = enabled;
    _intervalTimer?.cancel();
    _intervalTimer = null;
    if (enabled && (status == SafePathStatus.ready || status == SafePathStatus.result)) {
      _intervalTimer = Timer.periodic(_intervalCooldown, (_) {
        if (!_disposed &&
            intervalScanEnabled &&
            (status == SafePathStatus.ready || status == SafePathStatus.result)) {
          unawaited(scanSurroundings(fromInterval: true));
        }
      });
    }
    notifyListeners();
  }

  void setHapticAlert(bool enabled) {
    if (_disposed) return;
    hapticAlertEnabled = enabled;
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
    return res.accessibleSummary();
  }

  void _maybeEmitAlerts(DepthEstimationResult result, {required bool fromInterval}) {
    final summary = result.zoneSummary;
    if (!result.isUncertain && summary.dominantZone != DepthZone.clear) {
      if (hapticAlertEnabled) {
        final now = _clock();
        if (_lastHapticAt == null || now.difference(_lastHapticAt!) >= _intervalCooldown) {
          _lastHapticAt = now;
          AppFeedback.medium();
        }
      }
      if (!fromInterval) {
        unawaited(
          AppVoice.announce(
            result.accessibleSummary(),
            announceKey: 'safepath_${summary.dominantZone.name}',
            cooldown: _intervalCooldown,
          ),
        );
      }
    }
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
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    imagePath = null;
    unawaited(_safeDisposeResources());
    super.dispose();
  }
}
