import 'package:flutter/services.dart';

import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../data/audio_features.dart';

/// Individual audio class score produced by an [AudioEventClassifier].
class AudioClassScore {
  const AudioClassScore({
    required this.label,
    required this.confidence,
    this.uncertain = false,
  });

  final String label;
  final double confidence;
  final bool uncertain;
}

/// Structured result from an audio event classifier (single-label or multi-label).
class AudioClassificationResult {
  const AudioClassificationResult({
    required this.modelVersion,
    required this.datasetSource,
    required this.reportedModelAccuracy,
    required this.reportedMacroF1,
    required this.predictions,
    required this.topPrediction,
    required this.isMultiLabel,
    required this.isUncertain,
    this.uncertainReason,
    this.diagnostics,
    required this.timestamp,
  });

  final String modelVersion;
  final String datasetSource;
  final double reportedModelAccuracy;
  final double reportedMacroF1;
  final List<AudioClassScore> predictions;
  final AudioClassScore? topPrediction;
  final bool isMultiLabel;
  final bool isUncertain;
  final String? uncertainReason;
  final AudioInputDiagnostics? diagnostics;
  final DateTime timestamp;
}

/// Model-agnostic seam for local audio event classification (ESC-50, YAMNet, etc.).
abstract class AudioEventClassifier {
  String get modelVersion;
  bool get isMultiLabel;
  List<String> get supportedClasses;

  Future<void> initialize();

  Future<AudioClassificationResult> classify(
    WavAudioData wav,
    List<double> mfccFeatures,
    AudioInputDiagnostics diagnostics,
  );
}

/// Research metadata entry for bundled and candidate audio models.
class AudioModelSpec {
  const AudioModelSpec({
    required this.id,
    required this.displayName,
    required this.approximateSizeMb,
    required this.license,
    required this.classCount,
    required this.sampleRateHz,
    required this.windowSeconds,
    required this.isMultiLabel,
    required this.bundled,
    required this.statusNote,
  });

  final String id;
  final String displayName;
  final double approximateSizeMb;
  final String license;
  final int classCount;
  final int sampleRateHz;
  final double windowSeconds;
  final bool isMultiLabel;
  final bool bundled;
  final String statusNote;
}

/// Metadata catalog documenting the bundled ESC-50 MLP and researched upgrades.
abstract final class AudioModelResearchCatalog {
  static const AudioModelSpec esc50MlpV1 = AudioModelSpec(
    id: Esc50AudioEventClassifier.defaultModelVersion,
    displayName: 'BioSense ESC-50 Animal MLP v1',
    approximateSizeMb: 0.05,
    license: 'CC BY-NC 3.0 (dataset attribution; non-commercial research)',
    classCount: 10,
    sampleRateHz: 44100,
    windowSeconds: 5.0,
    isMultiLabel: false,
    bundled: true,
    statusNote: 'Bundled baseline (43.37% accuracy / 0.4300 macro-F1 on held-out split).',
  );

  /// Researched multi-label general environmental audio upgrade candidate.
  /// Explicitly NOT bundled until approved and integrated.
  static const AudioModelSpec yamnetAudioSet = AudioModelSpec(
    id: 'yamnet-audioset-tflite',
    displayName: 'YAMNet (AudioSet 521-class)',
    approximateSizeMb: 3.7,
    license: 'Apache 2.0',
    classCount: 521,
    sampleRateHz: 16000,
    windowSeconds: 0.975,
    isMultiLabel: true,
    bundled: false,
    statusNote: 'Researched candidate awaiting approval; not bundled in assets.',
  );

  static const List<AudioModelSpec> catalog = [
    esc50MlpV1,
    yamnetAudioSet,
  ];
}

/// Bundled ESC-50 10-class animal sound classifier backed by [MlpEngine].
class Esc50AudioEventClassifier implements AudioEventClassifier {
  Esc50AudioEventClassifier({
    MlpEngine? engine,
    Future<MlpEngine> Function()? engineLoader,
    this.confidenceThreshold = 0.5,
    DateTime Function()? clock,
  })  : _engine = engine,
        _engineLoader = engineLoader,
        _clock = clock ?? DateTime.now;

  static const String defaultModelVersion = 'biosense-esc50-mlp-v1';
  static const String defaultDatasetSource =
      'ESC-50 animal subset (10 classes, 400 clips, CC BY-NC 3.0)';
  static const double esc50ReportedAccuracy = 0.4337;
  static const double esc50ReportedMacroF1 = 0.4300;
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

  MlpEngine? _engine;
  final Future<MlpEngine> Function()? _engineLoader;
  final double confidenceThreshold;
  final DateTime Function() _clock;
  Future<MlpEngine>? _loadingFuture;

  @override
  String get modelVersion => _engine?.model.modelVersion ?? defaultModelVersion;

  @override
  bool get isMultiLabel => false;

  @override
  List<String> get supportedClasses =>
      _engine?.model.labels ?? defaultSupportedClasses;

  @override
  Future<void> initialize() async {
    if (_engine != null) return;
    _loadingFuture ??= _loadEngine();
    _engine = await _loadingFuture!;
  }

  Future<MlpEngine> _loadEngine() async {
    final loader = _engineLoader;
    if (loader != null) return loader();
    final source = await rootBundle.loadString('assets/models/biosense-esc50-mlp-v1.json');
    return MlpEngine(parseManifestString(source));
  }

  @override
  Future<AudioClassificationResult> classify(
    WavAudioData wav,
    List<double> mfccFeatures,
    AudioInputDiagnostics diagnostics,
  ) async {
    final timestamp = _clock();

    if (diagnostics.isNearSilence) {
      return AudioClassificationResult(
        modelVersion: modelVersion,
        datasetSource: defaultDatasetSource,
        reportedModelAccuracy: esc50ReportedAccuracy,
        reportedMacroF1: esc50ReportedMacroF1,
        predictions: const [],
        topPrediction: null,
        isMultiLabel: false,
        isUncertain: true,
        uncertainReason: 'Input audio was near silence (< -55 dBFS)',
        diagnostics: diagnostics,
        timestamp: timestamp,
      );
    }

    await initialize();
    final engine = _engine!;
    final raw = engine.classify(mfccFeatures, threshold: confidenceThreshold);

    final scores = <AudioClassScore>[
      for (var i = 0; i < raw.labels.length; i++)
        AudioClassScore(
          label: raw.labels[i],
          confidence: raw.probabilities[i],
          uncertain: raw.probabilities[i] < confidenceThreshold,
        ),
    ]..sort((a, b) => b.confidence.compareTo(a.confidence));

    final top = scores.isEmpty ? null : scores.first;
    final uncertain = raw.unknown || top == null || top.confidence < confidenceThreshold;
    final reason = uncertain
        ? 'Top confidence (${((top?.confidence ?? 0.0) * 100).toStringAsFixed(0)}%) was below the ${(confidenceThreshold * 100).toStringAsFixed(0)}% threshold.'
        : null;

    return AudioClassificationResult(
      modelVersion: engine.model.modelVersion,
      datasetSource: defaultDatasetSource,
      reportedModelAccuracy: esc50ReportedAccuracy,
      reportedMacroF1: esc50ReportedMacroF1,
      predictions: List.unmodifiable(scores),
      topPrediction: top,
      isMultiLabel: false,
      isUncertain: uncertain,
      uncertainReason: reason,
      diagnostics: diagnostics,
      timestamp: timestamp,
    );
  }
}
