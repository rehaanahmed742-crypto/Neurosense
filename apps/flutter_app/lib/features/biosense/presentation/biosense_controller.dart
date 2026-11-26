import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../data/audio_capture.dart';
import '../data/audio_features.dart';

enum BioSenseStatus { idle, starting, recording, analyzing, result, error, unsupported }

/// Owns a short recording, extracts features, and classifies locally.
/// The recording is deleted immediately after inference.
class BioSenseController extends ChangeNotifier {
  BioSenseController({
    AudioCapture? capture,
    Future<bool> Function()? microphonePermission,
    Future<String> Function()? temporaryPath,
    MlpEngine? engine,
  })  : _capture = capture ?? RecordAudioCapture(),
        _permission = microphonePermission ?? _defaultPermission,
        _temporaryPath = temporaryPath ?? _defaultTemporaryPath,
        _engine = engine;

  final AudioCapture _capture;
  final Future<bool> Function() _permission;
  final Future<String> Function() _temporaryPath;
  final MlpEngine? _engine;
  Future<MlpEngine>? _engineCache;

  BioSenseStatus status = BioSenseStatus.idle;
  String? errorMessage;
  GesturePrediction? prediction;
  int featureCount = 0;

  bool get isRecording => status == BioSenseStatus.recording;

  static Future<bool> _defaultPermission() async =>
      (await Permission.microphone.request()).isGranted;

  static Future<String> _defaultTemporaryPath() async =>
      (await getTemporaryDirectory()).path;

  Future<MlpEngine> _loadEngine() async {
    final injected = _engine;
    if (injected != null) return injected;
    final source = await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  Future<void> start() async {
    if (status == BioSenseStatus.starting || status == BioSenseStatus.recording) return;
    status = BioSenseStatus.starting;
    errorMessage = null;
    prediction = null;
    notifyListeners();

    if (defaultTargetPlatform != TargetPlatform.android) {
      status = BioSenseStatus.unsupported;
      errorMessage = 'BioSense microphone inference is only verified on Android in this build.';
      notifyListeners();
      return;
    }
    try {
      if (!await _permission()) {
        status = BioSenseStatus.error;
        errorMessage = 'Microphone permission was denied. Allow microphone access in system settings.';
        notifyListeners();
        return;
      }
      if (!await _capture.hasPermission()) {
        status = BioSenseStatus.error;
        errorMessage = 'The audio recorder reports no microphone permission.';
        notifyListeners();
        return;
      }
      final directory = await _temporaryPath();
      await _capture.startWav(
        path: '$directory/neurosense_biosense.wav',
        sampleRate: 44100,
        channels: 1,
      );
      status = BioSenseStatus.recording;
      notifyListeners();
    } catch (error) {
      status = BioSenseStatus.error;
      errorMessage = 'Could not start recording: $error';
      notifyListeners();
    }
  }

  Future<void> stopAndAnalyze() async {
    if (status != BioSenseStatus.recording) return;
    status = BioSenseStatus.analyzing;
    notifyListeners();
    String? path;
    try {
      path = await _capture.stop();
      if (path == null) {
        status = BioSenseStatus.error;
        errorMessage = 'The recorder returned no audio file.';
        notifyListeners();
        return;
      }
      final bytes = await File(path).readAsBytes();
      final features = wavBytesToFeatures(Uint8List.fromList(bytes));
      featureCount = features.length;
      _engineCache ??= _loadEngine();
      final engine = await _engineCache!;
      prediction = engine.classify(features, threshold: 0.5);
      status = BioSenseStatus.result;
      AppFeedback.medium();
      final result = prediction!;
      AppVoice.announce(
        result.unknown ? 'Uncertain sound' : 'Possible class ${result.label}',
      );
      notifyListeners();
    } catch (error) {
      status = BioSenseStatus.error;
      errorMessage = 'Could not analyse the recording: $error';
      notifyListeners();
    } finally {
      // Privacy: never keep the user's recording after inference.
      if (path != null) {
        try {
          File(path).deleteSync();
        } catch (_) {
          // Best-effort removal; no recording is stored in app data.
        }
      }
    }
  }

  void reset() {
    prediction = null;
    featureCount = 0;
    status = BioSenseStatus.idle;
    errorMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_capture.dispose());
    super.dispose();
  }
}
