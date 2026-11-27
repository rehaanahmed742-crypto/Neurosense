import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../data/object_detection.dart';

enum MindPictureStatus { idle, initializing, ready, analyzing, result, error, unsupported }

enum MindPictureAction { initialize, capture, analyzeFile }

class MindPictureController extends ChangeNotifier {
  MindPictureController({
    ObjectDetectorService? detector,
    ImageCapture? capture,
    this.imageWidth = 640,
    this.imageHeight = 480,
    Duration operationTimeout = const Duration(seconds: 15),
  })  : _detector = detector ?? MediaPipeObjectDetectorService(),
        _capture = capture ?? CameraImageCapture(),
        _operationTimeout = operationTimeout {
    try {
      _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
    } catch (_) {
      // Allow constructing without WidgetsBinding in headless unit tests.
    }
  }

  final ObjectDetectorService _detector;
  final ImageCapture _capture;
  final Duration _operationTimeout;
  AppLifecycleListener? _lifecycleListener;

  /// Actual pixel dimensions of the captured image, used for overlay scaling
  /// and coarse left/middle/right position descriptions.
  int imageWidth;
  int imageHeight;

  MindPictureStatus status = MindPictureStatus.idle;
  String? errorMessage;
  String? errorCode;
  MindPictureAction? lastFailedAction;
  String? imagePath;
  List<DetectedObject> detections = const [];

  bool _disposed = false;
  bool _isInitialized = false;
  bool _detectorInitialized = false;
  bool _ownsCurrentImage = false;
  String? _lastAnalyzedFilePath;
  int _generation = 0;
  Timer? _activeTimer;

  Object? get previewController => _capture.previewController;
  bool get hasResult => detections.isNotEmpty;
  bool get hasCaptured => imagePath != null && status == MindPictureStatus.result;

  Future<void> initialize() async {
    if (_disposed) return;
    if (status == MindPictureStatus.initializing || status == MindPictureStatus.analyzing) return;
    if (_isInitialized && (status == MindPictureStatus.ready || status == MindPictureStatus.result)) {
      return;
    }

    final generation = ++_generation;
    _isInitialized = false;
    _detectorInitialized = false;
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
      status = MindPictureStatus.ready;
    } catch (error) {
      await _safeDisposeResources();
      _isInitialized = false;
      _detectorInitialized = false;
      if (_disposed || generation != _generation) return;
      _setError(error, MindPictureAction.initialize);
    }

    if (!_disposed && generation == _generation) {
      notifyListeners();
    }
  }

  Future<void> captureAndAnalyze() async {
    if (_disposed) return;
    if (status != MindPictureStatus.ready && status != MindPictureStatus.result) return;

    final generation = ++_generation;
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
      final previousPath = imagePath;
      final wasOwned = _ownsCurrentImage;
      imagePath = capturedPath;
      _ownsCurrentImage = true;
      capturedPath = null;
      if (wasOwned && previousPath != null && previousPath != imagePath) {
        _deleteTempFile(previousPath);
      }
      detections = result.objects;
      if (result.imageWidth > 0) imageWidth = result.imageWidth;
      if (result.imageHeight > 0) imageHeight = result.imageHeight;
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
    if (status == MindPictureStatus.initializing || status == MindPictureStatus.analyzing) return;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;

    final generation = ++_generation;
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

      final previousPath = imagePath;
      final wasOwned = _ownsCurrentImage;
      imagePath = trimmed;
      _ownsCurrentImage = false;
      if (wasOwned && previousPath != null && previousPath != imagePath) {
        _deleteTempFile(previousPath);
      }
      detections = result.objects;
      if (result.imageWidth > 0) imageWidth = result.imageWidth;
      if (result.imageHeight > 0) imageHeight = result.imageHeight;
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
    if (lastFailedAction == MindPictureAction.analyzeFile && _lastAnalyzedFilePath != null) {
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
    if (status == MindPictureStatus.analyzing || status == MindPictureStatus.initializing) return;
    _generation++;
    _cancelActiveTimer();
    if (_ownsCurrentImage) {
      _deleteTempFile(imagePath);
    }
    _ownsCurrentImage = false;
    _lastAnalyzedFilePath = null;
    imagePath = null;
    detections = const [];
    errorMessage = null;
    errorCode = null;
    lastFailedAction = null;
    status = _isInitialized ? MindPictureStatus.ready : MindPictureStatus.idle;
    notifyListeners();
  }

  /// Deterministic natural-language 2D summary generated strictly from detected
  /// labels and horizontal image positions (never distance, depth, or collision claims).
  String sceneSummary() {
    if (detections.isEmpty) return 'No supported objects were detected.';
    final phrases = <String>[
      for (final object in detections.take(5))
        '${_indefiniteArticle(object.label)} ${_positionPhrase(object.horizontalPosition(imageWidth))}',
    ];
    final joined = switch (phrases.length) {
      1 => phrases.first,
      2 => '${phrases[0]} and ${phrases[1]}',
      _ => '${phrases.sublist(0, phrases.length - 1).join(', ')}, and ${phrases.last}',
    };
    if (detections.length > 5) {
      return 'Detected $joined, plus ${detections.length - 5} more.';
    }
    return 'Detected $joined.';
  }

  static String _indefiniteArticle(String rawLabel) {
    final label = rawLabel.trim();
    if (label.isEmpty) return 'an object';
    final first = label[0].toLowerCase();
    final article = (first == 'a' || first == 'e' || first == 'i' || first == 'o' || first == 'u')
        ? 'an'
        : 'a';
    return '$article $label';
  }

  static String _positionPhrase(String horizontalPosition) => switch (horizontalPosition) {
        'left side of the image' => 'on the left side of the image',
        'right side of the image' => 'on the right side of the image',
        'middle of the image' => 'in the middle of the image',
        _ => 'at an unknown position in the image',
      };

  String voiceDescription() {
    if (detections.isEmpty) return 'No objects were detected.';
    final names = <String>[
      for (final object in detections.take(5))
        '${object.label}, ${(object.score * 100).toStringAsFixed(0)} percent, '
        '${object.horizontalPosition(imageWidth)}',
    ];
    return 'Detected: ${names.join('; ')}. Positions are approximate image positions, '
        'not distances.';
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
      errorMessage = 'Camera permission was denied. Allow camera access in system settings to use MindPicture.';
    } else {
      errorCode = 'general';
      errorMessage = (action == MindPictureAction.capture || action == MindPictureAction.analyzeFile)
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
    await Future.wait([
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
    ]);
  }

  @visibleForTesting
  void handleLifecycleChange(AppLifecycleState state) => _onLifecycle(state);

  void _onLifecycle(AppLifecycleState state) {
    if (_disposed) return;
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
      errorMessage = null;
      errorCode = null;
      lastFailedAction = null;
      status = MindPictureStatus.idle;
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
