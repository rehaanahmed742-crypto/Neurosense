import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/inference/manifest_model.dart';
import '../../../core/inference/mlp_engine.dart';
import '../domain/multi_hand_landmarks.dart';
import '../domain/temporal_landmark_buffer.dart';

/// Availability state of the dedicated Indian Sign Language (ISL) model.
enum IslModelAvailability { unknown, available, unavailable, error }

/// Loads and runs the dedicated ISL bimanual model (`assets/models/isl-bimanual-mlp-v1.json`)
/// or an injected test [MlpEngine].
///
/// When the dedicated ISL asset is not bundled, [load] reports
/// [IslModelAvailability.unavailable] and [classify] returns `null`.
/// HaGRIDv2 generic gesture outputs are **never** substituted for ISL.
class IslInferenceService {
  IslInferenceService({
    MlpEngine? engine,
    Future<String?> Function(String assetPath)? assetLoader,
    this.assetPath = defaultModelAssetPath,
    this.negativeLabels = defaultNegativeLabels,
  })  : _injectedEngine = engine,
        _assetLoader = assetLoader ?? _defaultAssetLoader {
    if (engine != null) {
      _engine = engine;
      _availability = IslModelAvailability.available;
    }
  }

  static const String defaultModelAssetPath =
      'assets/models/isl-bimanual-mlp-v1.json';
  static const String defaultTemporalAssetPath =
      'assets/models/isl-temporal-seq-v1.json';
  static const String defaultAslAssetPath =
      'assets/models/asl-temporal-seq-v1.json';
  static const String defaultIslProtoAssetPath =
      'assets/models/isl-proto-encoder-v1.json';
  static const String defaultAslProtoAssetPath =
      'assets/models/asl-proto-encoder-v1.json';
  static const Set<String> defaultNegativeLabels = {
    'no_gesture',
    'no_sign',
    'none',
    'background',
  };

  final MlpEngine? _injectedEngine;
  final Future<String?> Function(String assetPath) _assetLoader;
  final String assetPath;
  final Set<String> negativeLabels;

  MlpEngine? _engine;
  IslModelAvailability _availability = IslModelAvailability.unknown;
  String? _errorMessage;
  Future<IslModelAvailability>? _inFlightLoad;

  IslModelAvailability get availability => _availability;
  bool get isAvailable =>
      _availability == IslModelAvailability.available && _engine != null;
  String? get modelVersion => _engine?.model.modelVersion;
  String? get modelName => _engine?.model.name;
  List<String> get labels => _engine?.model.labels ?? const [];
  String? get errorMessage => _errorMessage;

  static Future<String?> _defaultAssetLoader(String path) async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      if (!manifest.listAssets().contains(path)) {
        return null;
      }
      return await rootBundle.loadString(path);
    } catch (_) {
      // Fall back to direct rootBundle load in case test bundles omit AssetManifest.
      try {
        return await rootBundle.loadString(path);
      } catch (_) {
        return null;
      }
    }
  }

  /// Ensures the dedicated ISL model is loaded if present in assets.
  Future<IslModelAvailability> load() async {
    if (_injectedEngine != null) {
      _engine = _injectedEngine;
      _errorMessage = null;
      _availability = IslModelAvailability.available;
      return _availability;
    }
    if (_availability == IslModelAvailability.available && _engine != null) {
      return _availability;
    }
    final existing = _inFlightLoad;
    if (existing != null) {
      return existing;
    }

    final future = _performLoad();
    _inFlightLoad = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightLoad, future)) {
        _inFlightLoad = null;
      }
    }
  }

  Future<IslModelAvailability> _performLoad() async {
    try {
      final raw = await _assetLoader(assetPath);
      if (raw == null || raw.trim().isEmpty) {
        _engine = null;
        _errorMessage = null;
        _availability = IslModelAvailability.unavailable;
        return _availability;
      }
      final manifest = raw.length > 512 * 1024
          ? await compute(parseManifestString, raw)
          : parseManifestString(raw);
      const temporalDim =
          TemporalLandmarkBuffer.defaultMaxFrames * BimanualFeatureExtractor.featureDim;
      if (manifest.inputSize != BimanualFeatureExtractor.featureDim &&
          manifest.inputSize != temporalDim) {
        _engine = null;
        _errorMessage =
            'ISL model input size ${manifest.inputSize} does not match 93 or $temporalDim features.';
        _availability = IslModelAvailability.error;
        return _availability;
      }
      _engine = MlpEngine(manifest);
      _errorMessage = null;
      _availability = IslModelAvailability.available;
      return _availability;
    } on ManifestFormatException catch (error) {
      _engine = null;
      _errorMessage = 'Invalid ISL model manifest: ${error.message}';
      _availability = IslModelAvailability.error;
      return _availability;
    } catch (error) {
      _engine = null;
      _errorMessage = 'Failed to load ISL model: $error';
      _availability = IslModelAvailability.error;
      return _availability;
    }
  }

  /// Classifies a bimanual 93-float [frameFeatures] vector (or flattened
  /// [sequence] when the loaded ISL model expects temporal input).
  ///
  /// Returns `null` when the ISL model is unavailable.
  GesturePrediction? classify({
    required List<double> frameFeatures,
    TemporalSequenceResult? sequence,
    double threshold = 0.6,
  }) {
    final engine = _engine;
    if (_availability != IslModelAvailability.available || engine == null) {
      return null;
    }

    final expectedSize = engine.model.inputSize;
    List<double>? input;
    if (expectedSize == frameFeatures.length) {
      input = frameFeatures;
    } else if (sequence != null) {
      final flat = sequence.flatten();
      if (expectedSize == flat.length) {
        input = flat;
      }
    }
    if (input == null) {
      return null;
    }

    return engine.classify(
      input,
      threshold: threshold,
      negativeLabels: negativeLabels,
    );
  }
}
