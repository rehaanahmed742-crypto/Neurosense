import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../data/audio_capture.dart';
import '../data/audio_features.dart';

enum BioSenseStatus { idle, starting, recording, analyzing, result, error, unsupported }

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

List<double> _extractWavFeaturesIsolate(Uint8List bytes) => wavBytesToFeatures(bytes);

/// Owns a short recording, extracts features, and classifies locally.
/// The recording is deleted immediately after inference or cancellation.
class BioSenseController extends ChangeNotifier {
  BioSenseController({
    AudioCapture? capture,
    Future<bool> Function()? microphonePermission,
    Future<String> Function()? temporaryPath,
    MlpEngine? engine,
    Future<MlpEngine> Function()? engineLoader,
    Duration maxRecordingDuration = defaultMaxRecordingDuration,
  })  : _capture = capture,
        _permission = microphonePermission ?? _defaultPermission,
        _temporaryPath = temporaryPath ?? _defaultTemporaryPath,
        _engine = engine,
        _engineLoader = engineLoader,
        _maxRecordingDuration = maxRecordingDuration {
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  static const Duration minRecordingDuration = Duration(milliseconds: 500);
  static const Duration defaultMaxRecordingDuration = Duration(seconds: 15);
  static const int maxHistoryEntries = 10;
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
  Future<MlpEngine>? _engineCache;

  AudioCapture get _resolvedCapture => _capture ??= RecordAudioCapture();

  BioSenseStatus status = BioSenseStatus.idle;
  String? errorMessage;
  String? errorCode;
  GesturePrediction? prediction;
  int featureCount = 0;
  Duration recordingDuration = Duration.zero;
  List<BioSenseHistoryEntry> history = const [];

  String? _activeRecordingPath;
  Timer? _elapsedTimer;
  Timer? _maxDurationTimer;
  Stopwatch? _recordingClock;
  bool _disposed = false;

  bool get isRecording => status == BioSenseStatus.recording;
  Duration get maxRecordingDuration => _maxRecordingDuration;
  List<String> get supportedClasses =>
      _engine?.model.labels ?? defaultSupportedClasses;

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
      // Best-effort removal; no recording is stored in app data.
    }
  }

  void _stopTimers() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _maxDurationTimer?.cancel();
    _maxDurationTimer = null;
    _recordingClock?.stop();
    _recordingClock = null;
  }

  void _startRecordingTimers() {
    _stopTimers();
    final clock = Stopwatch()..start();
    _recordingClock = clock;
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_disposed || status != BioSenseStatus.recording) return;
      recordingDuration = clock.elapsed;
      _safeNotifyListeners();
    });
    _maxDurationTimer = Timer(_maxRecordingDuration, () {
      if (_disposed || status != BioSenseStatus.recording) return;
      recordingDuration = _maxRecordingDuration;
      unawaited(stopAndAnalyze());
    });
  }

  Future<MlpEngine> _loadEngine() async {
    final injected = _engine;
    if (injected != null) return injected;
    final loader = _engineLoader;
    if (loader != null) return loader();
    final source = await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  Future<void> start() async {
    if (_disposed ||
        status == BioSenseStatus.starting ||
        status == BioSenseStatus.recording ||
        status == BioSenseStatus.analyzing) {
      return;
    }
    status = BioSenseStatus.starting;
    errorMessage = null;
    errorCode = null;
    prediction = null;
    featureCount = 0;
    recordingDuration = Duration.zero;
    _safeNotifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      status = BioSenseStatus.unsupported;
      errorMessage = 'BioSense microphone inference is only verified on Android in this build.';
      _safeNotifyListeners();
      return;
    }
    try {
      final granted = await _permission();
      if (_disposed) return;
      if (!granted) {
        status = BioSenseStatus.error;
        errorCode = 'permission';
        errorMessage =
            'Microphone permission was denied. Allow microphone access in system settings.';
        _safeNotifyListeners();
        return;
      }
      final recorderGranted = await _resolvedCapture.hasPermission();
      if (_disposed) return;
      if (!recorderGranted) {
        status = BioSenseStatus.error;
        errorCode = 'permission';
        errorMessage = 'The audio recorder reports no microphone permission.';
        _safeNotifyListeners();
        return;
      }
      final directory = await _temporaryPath();
      if (_disposed) return;
      final recordingPath = '$directory/neurosense_biosense.wav';
      _activeRecordingPath = recordingPath;
      await _resolvedCapture.startWav(
        path: recordingPath,
        sampleRate: 44100,
        channels: 1,
      );
      if (_disposed) {
        _deleteFileBestEffort(recordingPath);
        _activeRecordingPath = null;
        return;
      }
      _startRecordingTimers();
      status = BioSenseStatus.recording;
      _safeNotifyListeners();
    } catch (error) {
      _stopTimers();
      _deleteFileBestEffort(_activeRecordingPath);
      _activeRecordingPath = null;
      if (_disposed) return;
      status = BioSenseStatus.error;
      errorCode = 'recording';
      errorMessage = 'Could not start recording: $error';
      _safeNotifyListeners();
    }
  }

  Future<void> stopAndAnalyze() async {
    if (_disposed || status != BioSenseStatus.recording) return;
    _stopTimers();
    status = BioSenseStatus.analyzing;
    _safeNotifyListeners();
    String? path;
    try {
      path = await _resolvedCapture.stop();
      if (_disposed) return;
      if (path == null) {
        status = BioSenseStatus.error;
        errorCode = 'recording';
        errorMessage = 'The recorder returned no audio file.';
        _safeNotifyListeners();
        return;
      }
      final bytes = await File(path).readAsBytes();
      final features = await compute(_extractWavFeaturesIsolate, bytes);
      if (_disposed) return;
      featureCount = features.length;
      _engineCache ??= _loadEngine();
      final engine = await _engineCache!;
      if (_disposed) return;
      prediction = engine.classify(features, threshold: 0.5);
      final result = prediction!;
      history = List.unmodifiable(
        [
          BioSenseHistoryEntry(
            label: result.label,
            confidence: result.confidence,
            unknown: result.unknown,
            featureCount: featureCount,
            timestamp: DateTime.now(),
          ),
          ...history,
        ].take(maxHistoryEntries),
      );
      status = BioSenseStatus.result;
      AppFeedback.medium();
      unawaited(
        AppVoice.announce(
          result.unknown ? 'Uncertain sound' : 'Possible class ${result.label}',
        ),
      );
      _safeNotifyListeners();
    } on AudioFeatureException catch (error) {
      if (_disposed) return;
      status = BioSenseStatus.error;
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
      if (_disposed) return;
      status = BioSenseStatus.error;
      errorCode = 'analysis';
      errorMessage = 'Could not analyse the recording: $error';
      _safeNotifyListeners();
    } finally {
      // Privacy: never keep the user's recording after inference or failure.
      _deleteFileBestEffort(path);
      if (_activeRecordingPath != null && _activeRecordingPath != path) {
        _deleteFileBestEffort(_activeRecordingPath);
      }
      _activeRecordingPath = null;
    }
  }

  Future<void> _abortActiveRecording() async {
    _stopTimers();
    final activePath = _activeRecordingPath;
    _activeRecordingPath = null;
    try {
      final stoppedPath = await _capture?.stop();
      _deleteFileBestEffort(stoppedPath);
    } catch (_) {
      // Best-effort cleanup on background transition.
    }
    _deleteFileBestEffort(activePath);
    if (_disposed) return;
    recordingDuration = Duration.zero;
    if (status == BioSenseStatus.recording || status == BioSenseStatus.starting) {
      status = BioSenseStatus.idle;
      _safeNotifyListeners();
    }
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      if (status == BioSenseStatus.recording || status == BioSenseStatus.starting) {
        unawaited(_abortActiveRecording());
      }
    }
  }

  Future<void> retry() async {
    if (_disposed ||
        status == BioSenseStatus.starting ||
        status == BioSenseStatus.recording ||
        status == BioSenseStatus.analyzing) {
      return;
    }
    await start();
  }

  void reset() {
    if (_disposed) return;
    prediction = null;
    featureCount = 0;
    recordingDuration = Duration.zero;
    status = BioSenseStatus.idle;
    errorMessage = null;
    errorCode = null;
    _safeNotifyListeners();
  }

  @visibleForTesting
  void handleLifecycleForTest(AppLifecycleState state) => _onLifecycle(state);

  @override
  void dispose() {
    _disposed = true;
    _stopTimers();
    _lifecycleListener.dispose();
    final activePath = _activeRecordingPath;
    _activeRecordingPath = null;
    // Delete active temp audio immediately so callers/tests never observe
    // lingering audio after dispose(), and also stop any active capture.
    _deleteFileBestEffort(activePath);
    if (status == BioSenseStatus.recording || status == BioSenseStatus.starting) {
      unawaited(() async {
        try {
          final stoppedPath = await _capture?.stop();
          _deleteFileBestEffort(stoppedPath);
        } catch (_) {}
        _deleteFileBestEffort(activePath);
        await _capture?.dispose();
      }());
    } else if (_capture != null) {
      unawaited(_capture!.dispose());
    }
    super.dispose();
  }
}
