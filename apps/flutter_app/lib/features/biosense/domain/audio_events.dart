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

  /// Bundled multi-label general environmental audio classifier (521 AudioSet classes).
  static const AudioModelSpec yamnetAudioSet = AudioModelSpec(
    id: 'yamnet-audioset-tflite',
    displayName: 'YAMNet (AudioSet 521-class)',
    approximateSizeMb: 3.9,
    license: 'Apache 2.0',
    classCount: 521,
    sampleRateHz: 16000,
    windowSeconds: 0.975,
    isMultiLabel: true,
    bundled: true,
    statusNote:
        'Bundled Apache 2.0 521-class AudioSet multi-label classifier (16 kHz / 0.975 s window).',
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

/// Multi-label 521-class Google AudioSet YAMNet classifier backed by Android
/// TFLite (`YamnetAudioChannel`).
class YamnetAudioEventClassifier implements AudioEventClassifier {
  YamnetAudioEventClassifier({
    MethodChannel? channel,
    Future<Map<String, dynamic>> Function(List<double> samples, int sampleRate)?
        invoker,
    Future<void> Function()? initializer,
    this.confidenceThreshold = 0.25,
    this.maxPredictions = 8,
    DateTime Function()? clock,
  })  : _channel = channel ?? const MethodChannel(channelName),
        _invoker = invoker,
        _initializer = initializer,
        _clock = clock ?? DateTime.now;

  static const String channelName = 'com.neurosense.neurosense_x/yamnet';
  static const String defaultModelVersion = 'yamnet-audioset-tflite';
  static const String defaultDatasetSource =
      'Google AudioSet YAMNet (Apache 2.0, 521 classes; local mobile accuracy unmeasured)';
  static const int defaultSupportedClassCount = 521;
  static const double minReportedScore = 0.05;
  static const List<String> defaultSupportedClasses = [
    'Speech',
    'Child speech, kid speaking',
    'Conversation',
    'Dog',
    'Bark',
    'Cat',
    'Meow',
    'Bird',
    'Music',
    'Vehicle',
  ];

  final MethodChannel _channel;
  final Future<Map<String, dynamic>> Function(
    List<double> samples,
    int sampleRate,
  )? _invoker;
  final Future<void> Function()? _initializer;
  final double confidenceThreshold;
  final int maxPredictions;
  final DateTime Function() _clock;

  bool _initialized = false;
  Future<void>? _initFuture;
  int _supportedClassCount = defaultSupportedClassCount;
  List<String>? _dynamicSupportedClasses;

  @override
  String get modelVersion => defaultModelVersion;

  @override
  bool get isMultiLabel => true;

  int get supportedClassCount => _supportedClassCount;

  @override
  List<String> get supportedClasses =>
      _dynamicSupportedClasses ?? defaultSupportedClasses;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _initFuture ??= _performInitialize();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _performInitialize() async {
    final initializer = _initializer;
    if (initializer != null) {
      await initializer();
      _initialized = true;
      return;
    }
    if (_invoker != null) {
      _initialized = true;
      return;
    }
    final raw = await _channel.invokeMapMethod<Object?, Object?>('initialize');
    final count = (raw?['supportedClassCount'] as num?)?.toInt();
    if (count != null && count > 0) {
      _supportedClassCount = count;
    }
    final labelsRaw = raw?['supportedClasses'];
    if (labelsRaw is List) {
      final parsedLabels = labelsRaw
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      if (parsedLabels.isNotEmpty) {
        _dynamicSupportedClasses = List.unmodifiable(parsedLabels);
      }
    }
    _initialized = true;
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
        reportedModelAccuracy: 0.0,
        reportedMacroF1: 0.0,
        predictions: const [],
        topPrediction: null,
        isMultiLabel: true,
        isUncertain: true,
        uncertainReason: 'Input audio was near silence (< -55 dBFS)',
        diagnostics: diagnostics,
        timestamp: timestamp,
      );
    }

    await initialize();

    final samples = wav.samples.toList(growable: false);
    final response = _invoker != null
        ? await _invoker(samples, wav.rate)
        : _normalizeResponseMap(
            await _channel.invokeMapMethod<Object?, Object?>(
              'classifySamples',
              <String, Object?>{
                'samples': samples,
                'sampleRate': wav.rate,
              },
            ),
          );

    final count = (response['supportedClassCount'] as num?)?.toInt();
    if (count != null && count > 0) {
      _supportedClassCount = count;
    }

    final rawPredictions = response['predictions'];
    final parsed = <AudioClassScore>[];
    if (rawPredictions is List) {
      for (final item in rawPredictions) {
        if (item is Map) {
          final label = item['label']?.toString().trim() ?? '';
          final rawScore = item['confidence'];
          if (label.isNotEmpty && rawScore is num && rawScore.isFinite) {
            final score = rawScore.toDouble().clamp(0.0, 1.0);
            parsed.add(
              AudioClassScore(
                label: label,
                confidence: score,
                uncertain: score < confidenceThreshold,
              ),
            );
          }
        }
      }
    }

    parsed.sort((a, b) => b.confidence.compareTo(a.confidence));
    final filtered = parsed
        .where((score) => score.confidence >= minReportedScore)
        .take(maxPredictions)
        .toList(growable: false);

    final top = filtered.isEmpty ? null : filtered.first;
    final uncertain = top == null || top.confidence < confidenceThreshold;
    final reason = uncertain
        ? (top == null
            ? 'No AudioSet class exceeded the ${(minReportedScore * 100).toStringAsFixed(0)}% minimum score.'
            : 'Top confidence (${(top.confidence * 100).toStringAsFixed(0)}%) was below the ${(confidenceThreshold * 100).toStringAsFixed(0)}% threshold.')
        : null;

    return AudioClassificationResult(
      modelVersion: modelVersion,
      datasetSource: defaultDatasetSource,
      reportedModelAccuracy: 0.0,
      reportedMacroF1: 0.0,
      predictions: List.unmodifiable(filtered),
      topPrediction: top,
      isMultiLabel: true,
      isUncertain: uncertain,
      uncertainReason: reason,
      diagnostics: diagnostics,
      timestamp: timestamp,
    );
  }

  /// Best-effort native interpreter cleanup.
  Future<void> dispose() async {
    if (!_initialized) return;
    _initialized = false;
    if (_invoker != null || _initializer != null) return;
    try {
      await _channel.invokeMethod<bool>('dispose');
    } catch (_) {
      // Best-effort native cleanup.
    }
  }

  static Map<String, dynamic> _normalizeResponseMap(
    Map<Object?, Object?>? raw,
  ) {
    if (raw == null) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.key != null) entry.key.toString(): entry.value,
    };
  }
}
