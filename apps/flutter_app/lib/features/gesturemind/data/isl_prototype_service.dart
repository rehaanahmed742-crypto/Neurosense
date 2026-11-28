import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/inference/manifest_model.dart';
import '../domain/multi_hand_landmarks.dart';
import '../domain/temporal_landmark_buffer.dart';
import 'isl_inference_service.dart';

export 'isl_inference_service.dart' show IslModelAvailability;

final Float64List _float16ExpScales = Float64List.fromList([
  for (var exp = 0; exp < 31; exp++)
    exp == 0 ? 1.0 / 16777216.0 : math.pow(2.0, exp - 25).toDouble(),
]);

/// Decodes a 16-bit IEEE-754 binary16 bit pattern into a Dart [double].
///
/// Handles positive/negative zero, subnormals, normals, infinities, and NaN.
double decodeFloat16(int bits) {
  final raw = bits & 0xFFFF;
  final sign = (raw & 0x8000) != 0 ? -1.0 : 1.0;
  final exp = (raw >> 10) & 0x1F;
  final mant = raw & 0x03FF;

  if (exp == 0) {
    if (mant == 0) {
      return sign * 0.0;
    }
    return sign * mant * _float16ExpScales[0];
  }
  if (exp == 31) {
    return mant == 0 ? sign * double.infinity : double.nan;
  }
  return sign * (1024 + mant) * _float16ExpScales[exp];
}

/// Encodes a Dart [double] into an IEEE-754 binary16 16-bit integer using
/// round-to-nearest-even semantics.
@visibleForTesting
int encodeFloat16(double value) {
  final bytes = ByteData(8)..setFloat64(0, value, Endian.big);
  final hi = bytes.getUint32(0, Endian.big);
  final lo = bytes.getUint32(4, Endian.big);

  final sign16 = (hi >> 16) & 0x8000;
  final exp64 = (hi >> 20) & 0x7FF;
  final mantHi = hi & 0xFFFFF;

  if (exp64 == 0x7FF) {
    if (mantHi == 0 && lo == 0) {
      return sign16 | 0x7C00;
    }
    return sign16 | 0x7E00;
  }

  if (exp64 == 0) {
    // Double zero or double subnormal (< 2^-1022), which underflows float16.
    return sign16;
  }

  final exp = exp64 - 1023;
  final sigHi = 0x100000 | mantHi; // 21 significant bits (bit 20 is implicit 1).

  if (exp >= -14) {
    var exp16 = exp + 15;
    if (exp16 >= 31) {
      return sign16 | 0x7C00;
    }
    var mant16 = (sigHi >> 10) & 0x3FF;
    final roundBit = (sigHi >> 9) & 1;
    final sticky = ((sigHi & 0x1FF) != 0) || (lo != 0);
    if (roundBit != 0 && (sticky || (mant16 & 1) != 0)) {
      mant16++;
      if (mant16 == 0x400) {
        mant16 = 0;
        exp16++;
        if (exp16 >= 31) {
          return sign16 | 0x7C00;
        }
      }
    }
    return sign16 | (exp16 << 10) | mant16;
  }

  if (exp < -25) {
    return sign16;
  }

  // Subnormal range: -25 <= exp <= -15.
  final shift = -4 - exp; // 11 (for exp=-15) .. 21 (for exp=-25)
  var mant16 = sigHi >> shift;
  final roundBit = (sigHi >> (shift - 1)) & 1;
  final lowerMask = (1 << (shift - 1)) - 1;
  final sticky = ((sigHi & lowerMask) != 0) || (lo != 0);
  if (roundBit != 0 && (sticky || (mant16 & 1) != 0)) {
    mant16++;
  }
  // If mant16 carries to 0x400, it naturally becomes exp16=1, mant16=0 (0x0400).
  return sign16 | mant16;
}

/// Single retrieved candidate from the on-device ISL prototype dictionary.
class IslPrototypeMatch {
  const IslPrototypeMatch({
    required this.label,
    required this.similarity,
    required this.sourceTag,
    this.isOneShotDictionaryEntry = false,
  });

  final String label;
  final double similarity;
  final String sourceTag;
  final bool isOneShotDictionaryEntry;
}

/// Top-K retrieval result returned by [IslPrototypeService.classify].
class IslPrototypePrediction {
  const IslPrototypePrediction({
    required this.matches,
    required this.topMatch,
    required this.unknown,
    required this.threshold,
    required this.prototypeCount,
    required this.latencyMs,
  });

  final List<IslPrototypeMatch> matches;
  final IslPrototypeMatch? topMatch;
  final bool unknown;
  final double threshold;
  final int prototypeCount;
  final double latencyMs;

  String get label => unknown || topMatch == null ? 'unknown' : topMatch!.label;
  double get confidence => topMatch?.similarity ?? 0.0;
}

/// Parsed, validated manifest for the `isl-proto-10k-v1` prototype retrieval
/// model.
///
/// Decodes base64 little-endian IEEE-754 `float16` prototypes into a flat
/// [Float32List] (`prototypeCount * embeddingDim`) once at load time.
class IslPrototypeManifest {
  const IslPrototypeManifest({
    required this.formatVersion,
    required this.modelVersion,
    required this.inputSize,
    required this.embeddingDim,
    required this.mean,
    required this.standardDeviation,
    required this.encoderLayers,
    required this.labels,
    required this.sourceTags,
    required this.prototypeCount,
    required this.prototypes,
    this.metadata = const {},
  });

  final int formatVersion;
  final String modelVersion;
  final int inputSize;
  final int embeddingDim;
  final List<double> mean;
  final List<double> standardDeviation;
  final List<DenseLayer> encoderLayers;
  final List<String> labels;
  final List<String> sourceTags;
  final int prototypeCount;

  /// Flat row-major `[prototypeCount x embeddingDim]` buffer decoded once at
  /// load time from `prototypesB64`.
  final Float32List prototypes;
  final Map<String, dynamic> metadata;

  /// Parses a JSON string in `isl-proto-10k-v1` format into an
  /// [IslPrototypeManifest].
  static IslPrototypeManifest fromJsonString(String source) {
    try {
      return fromJson(jsonDecode(source));
    } on ManifestFormatException {
      rethrow;
    } on FormatException catch (error) {
      throw ManifestFormatException('invalid JSON: ${error.message}');
    }
  }

  /// Parses and validates a decoded JSON object into an [IslPrototypeManifest].
  static IslPrototypeManifest fromJson(Object? json) {
    if (json is! Map) {
      throw const ManifestFormatException('prototype manifest root must be an object');
    }
    final root = Map<String, dynamic>.from(json);

    final formatVersionRaw = _pick(root, 'formatVersion', 'format_version');
    final int formatVersion;
    if (formatVersionRaw is int && formatVersionRaw == 1) {
      formatVersion = 1;
    } else if (formatVersionRaw is String &&
        formatVersionRaw == 'isl-proto-10k-v1') {
      formatVersion = 1;
    } else {
      throw ManifestFormatException(
        'unsupported formatVersion: $formatVersionRaw (expected 1 or isl-proto-10k-v1)',
      );
    }

    final modelVersionRaw = _pick(root, 'modelVersion', 'model_version');
    final modelVersion = modelVersionRaw?.toString() ?? 'unknown';

    final inputSizeRaw = _pick(root, 'inputSize', 'input_size');
    if (inputSizeRaw is! int || inputSizeRaw <= 0) {
      throw const ManifestFormatException('inputSize must be a positive integer');
    }

    final embeddingDimRaw = _pick(root, 'embeddingDim', 'embedding_dim');
    if (embeddingDimRaw is! int || embeddingDimRaw <= 0) {
      throw const ManifestFormatException('embeddingDim must be a positive integer');
    }

    var mean = const <double>[];
    var std = const <double>[];
    final normRaw = root['normalization'];
    if (normRaw != null) {
      if (normRaw is! Map) {
        throw const ManifestFormatException('normalization must be an object');
      }
      final normMap = Map<String, dynamic>.from(normRaw);
      mean = _expectFiniteDoubles(normMap['mean'], 'normalization.mean');
      std = _expectFiniteDoubles(normMap['std'], 'normalization.std');
      if (mean.length != inputSizeRaw || std.length != inputSizeRaw) {
        throw const ManifestFormatException(
          'normalization mean/std length must equal inputSize',
        );
      }
      for (final value in std) {
        if (value == 0.0) {
          throw const ManifestFormatException('normalization.std contains a zero');
        }
      }
    }

    final rawLayers = _pick(root, 'encoderLayers', 'encoder_layers');
    if (rawLayers is! List || rawLayers.isEmpty) {
      throw const ManifestFormatException(
        'encoderLayers must be a non-empty array',
      );
    }

    final layers = <DenseLayer>[];
    var previousSize = inputSizeRaw;
    for (final rawLayer in rawLayers) {
      if (rawLayer is! Map) {
        throw const ManifestFormatException('each encoderLayer must be an object');
      }
      final layerMap = Map<String, dynamic>.from(rawLayer);
      final layerType = layerMap['type'];
      if (layerType != null && layerType != 'dense') {
        throw ManifestFormatException('unsupported encoderLayer type: $layerType');
      }
      final unitsRaw = layerMap['units'];
      if (unitsRaw is! int || unitsRaw <= 0) {
        throw const ManifestFormatException(
          'encoderLayer units must be a positive integer',
        );
      }
      final activation = layerMap['activation'];
      if (activation is! String) {
        throw const ManifestFormatException('encoderLayer activation must be a string');
      }
      const supportedActivations = {'relu', 'linear', 'tanh', 'sigmoid'};
      if (!supportedActivations.contains(activation)) {
        throw ManifestFormatException('unsupported encoder activation: $activation');
      }

      final weights = _expectMatrix(layerMap['weights'], 'encoderLayer.weights');
      if (weights.length != previousSize) {
        throw ManifestFormatException(
          'encoderLayer weights must have $previousSize rows, got ${weights.length}',
        );
      }
      if (weights.first.length != unitsRaw) {
        throw ManifestFormatException(
          'encoderLayer weights must have $unitsRaw columns per row',
        );
      }
      final biases = _expectFiniteDoubles(layerMap['biases'], 'encoderLayer.biases');
      if (biases.length != unitsRaw) {
        throw ManifestFormatException(
          'encoderLayer biases must have $unitsRaw entries',
        );
      }

      layers.add(
        DenseLayer(
          units: unitsRaw,
          activation: activation,
          weights: weights,
          biases: biases,
        ),
      );
      previousSize = unitsRaw;
    }

    if (previousSize != embeddingDimRaw) {
      throw ManifestFormatException(
        'final encoderLayer units ($previousSize) must equal embeddingDim ($embeddingDimRaw)',
      );
    }

    final prototypeCountRaw = _pick(root, 'prototypeCount', 'prototype_count');
    if (prototypeCountRaw is! int || prototypeCountRaw < 0) {
      throw const ManifestFormatException(
        'prototypeCount must be a non-negative integer',
      );
    }

    final rawLabels = root['labels'];
    if (rawLabels is! List) {
      throw const ManifestFormatException('labels must be an array');
    }
    final labels = <String>[for (final item in rawLabels) item.toString()];
    if (labels.length != prototypeCountRaw) {
      throw ManifestFormatException(
        'labels length (${labels.length}) must equal prototypeCount ($prototypeCountRaw)',
      );
    }

    final rawSourceTags = _pick(root, 'sourceTags', 'source_tags');
    if (rawSourceTags is! List) {
      throw const ManifestFormatException('sourceTags must be an array');
    }
    final sourceTags = <String>[for (final item in rawSourceTags) item.toString()];
    if (sourceTags.length != prototypeCountRaw) {
      throw ManifestFormatException(
        'sourceTags length (${sourceTags.length}) must equal prototypeCount ($prototypeCountRaw)',
      );
    }

    final prototypesB64 = _pick(root, 'prototypesB64', 'prototypes_b64');
    if (prototypesB64 is! String) {
      throw const ManifestFormatException('prototypesB64 must be a base64 string');
    }

    final Uint8List rawBytes;
    try {
      rawBytes = base64Decode(prototypesB64);
    } on FormatException catch (error) {
      throw ManifestFormatException('invalid prototypesB64 base64: ${error.message}');
    }

    final expectedElements = prototypeCountRaw * embeddingDimRaw;
    final expectedBytes = expectedElements * 2;
    if (rawBytes.length != expectedBytes) {
      throw ManifestFormatException(
        'prototypesB64 decoded to ${rawBytes.length} bytes, expected $expectedBytes '
        '($prototypeCountRaw x $embeddingDimRaw float16)',
      );
    }

    final prototypes = Float32List(expectedElements);
    for (var i = 0; i < expectedElements; i++) {
      final bits = rawBytes[i * 2] | (rawBytes[i * 2 + 1] << 8);
      final decoded = decodeFloat16(bits);
      if (!decoded.isFinite) {
        throw ManifestFormatException(
          'prototype buffer contains non-finite float16 at index $i',
        );
      }
      prototypes[i] = decoded;
    }

    final metadataRaw = root['metadata'];
    final metadata = metadataRaw is Map
        ? Map<String, dynamic>.from(metadataRaw)
        : const <String, dynamic>{};

    return IslPrototypeManifest(
      formatVersion: formatVersion,
      modelVersion: modelVersion,
      inputSize: inputSizeRaw,
      embeddingDim: embeddingDimRaw,
      mean: List<double>.unmodifiable(mean),
      standardDeviation: List<double>.unmodifiable(std),
      encoderLayers: List<DenseLayer>.unmodifiable(layers),
      labels: List<String>.unmodifiable(labels),
      sourceTags: List<String>.unmodifiable(sourceTags),
      prototypeCount: prototypeCountRaw,
      prototypes: prototypes,
      metadata: metadata,
    );
  }

  static Object? _pick(Map<String, dynamic> map, String primary, String fallback) {
    return map.containsKey(primary) ? map[primary] : map[fallback];
  }

  static List<double> _expectFiniteDoubles(Object? value, String what) {
    if (value is! List) {
      throw ManifestFormatException('$what must be an array');
    }
    return [for (final item in value) _asFiniteDouble(item, what)];
  }

  static double _asFiniteDouble(Object? value, String what) {
    double? parsed;
    if (value is num) {
      parsed = value.toDouble();
    } else if (value is String) {
      parsed = double.tryParse(value);
    }
    if (parsed == null || !parsed.isFinite) {
      throw ManifestFormatException('$what contains a non-finite or non-numeric value: $value');
    }
    return parsed;
  }

  static List<List<double>> _expectMatrix(Object? value, String what) {
    if (value is! List) {
      throw ManifestFormatException('$what must be an array of arrays');
    }
    final matrix = <List<double>>[];
    for (final row in value) {
      matrix.add(_expectFiniteDoubles(row, '$what row'));
    }
    if (matrix.isEmpty) {
      throw ManifestFormatException('$what must not be empty');
    }
    final width = matrix.first.length;
    if (width == 0) {
      throw ManifestFormatException('$what rows must not be empty');
    }
    for (final row in matrix) {
      if (row.length != width) {
        throw ManifestFormatException('$what rows have inconsistent lengths');
      }
    }
    return matrix;
  }
}

/// Pure-Dart on-device ISL 10,000+ prototype retrieval engine.
///
/// Loads `assets/models/isl-proto-10k-v1.json` (or an injected
/// [IslPrototypeManifest]), encodes a temporal bimanual landmark sequence into
/// an L2-normalized 64-dim embedding, and retrieves Top-K cosine matches
/// across all prototypes without allocating per-prototype objects.
class IslPrototypeService {
  IslPrototypeService({
    IslPrototypeManifest? manifest,
    Future<String?> Function(String assetPath)? assetLoader,
    this.assetPath = defaultAssetPath,
  })  : _injectedManifest = manifest,
        _assetLoader = assetLoader ?? _defaultAssetLoader {
    if (manifest != null) {
      _setLoadedManifest(manifest);
    }
  }

  static const String defaultAssetPath = 'assets/models/isl-proto-10k-v1.json';
  static const String defaultIslProtoAssetPath =
      'assets/models/isl-proto-encoder-v1.json';
  static const String defaultAslProtoAssetPath =
      'assets/models/asl-proto-encoder-v1.json';
  static const int defaultInputSize =
      TemporalLandmarkBuffer.defaultMaxFrames * BimanualFeatureExtractor.featureDim;
  static const int defaultEmbeddingDim = 64;

  final IslPrototypeManifest? _injectedManifest;
  final Future<String?> Function(String assetPath) _assetLoader;
  final String assetPath;

  IslPrototypeManifest? _manifest;
  Float32List? _unitPrototypes;
  List<Float64List>? _flatLayerWeights;
  Set<String> _customOneShotTags = const {};
  IslModelAvailability _availability = IslModelAvailability.unknown;
  String? _errorMessage;
  Future<IslModelAvailability>? _inFlightLoad;

  IslModelAvailability get availability => _availability;
  bool get isAvailable =>
      _availability == IslModelAvailability.available &&
      _manifest != null &&
      _unitPrototypes != null;
  IslPrototypeManifest? get manifest => _manifest;
  String? get modelVersion => _manifest?.modelVersion;
  int get prototypeCount => _manifest?.prototypeCount ?? 0;
  int get embeddingDim => _manifest?.embeddingDim ?? 0;
  int get inputSize => _manifest?.inputSize ?? 0;
  String? get errorMessage => _errorMessage;

  static Future<String?> _defaultAssetLoader(String path) async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      if (!manifest.listAssets().contains(path)) {
        return null;
      }
      return await rootBundle.loadString(path);
    } catch (_) {
      try {
        return await rootBundle.loadString(path);
      } catch (_) {
        return null;
      }
    }
  }

  /// Ensures the ISL prototype retrieval model is loaded if present in assets.
  ///
  /// Returns [IslModelAvailability.unavailable] cleanly when the asset is not
  /// bundled yet and never fabricates placeholder weights.
  Future<IslModelAvailability> load() async {
    final injected = _injectedManifest;
    if (injected != null) {
      _setLoadedManifest(injected);
      return _availability;
    }
    if (_availability == IslModelAvailability.available && _manifest != null) {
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
        _clearLoadedState(IslModelAvailability.unavailable, null);
        return _availability;
      }
      final parsed = raw.length > 512 * 1024
          ? await compute(IslPrototypeManifest.fromJsonString, raw)
          : IslPrototypeManifest.fromJsonString(raw);
      _setLoadedManifest(parsed);
      return _availability;
    } on ManifestFormatException catch (error) {
      _clearLoadedState(
        IslModelAvailability.error,
        'Invalid ISL prototype manifest: ${error.message}',
      );
      return _availability;
    } catch (error) {
      _clearLoadedState(
        IslModelAvailability.error,
        'Failed to load ISL prototype model: $error',
      );
      return _availability;
    }
  }

  void _clearLoadedState(IslModelAvailability availability, String? error) {
    _manifest = null;
    _unitPrototypes = null;
    _flatLayerWeights = null;
    _customOneShotTags = const {};
    _errorMessage = error;
    _availability = availability;
  }

  void _setLoadedManifest(IslPrototypeManifest manifest) {
    final dim = manifest.embeddingDim;
    final count = manifest.prototypeCount;
    final src = manifest.prototypes;
    final unitProtos = Float32List(src.length);

    // Pre-normalize each prototype once so query-time cosine similarity is a
    // pure dot product even with float16 quantization rounding.
    for (var p = 0; p < count; p++) {
      final offset = p * dim;
      var normSq = 0.0;
      for (var d = 0; d < dim; d++) {
        final v = src[offset + d];
        normSq += v * v;
      }
      if (normSq > 0.0) {
        final invNorm = 1.0 / math.sqrt(normSq);
        for (var d = 0; d < dim; d++) {
          unitProtos[offset + d] = src[offset + d] * invNorm;
        }
      }
    }

    // Flatten layer weights row-major for cache-friendly encoder forward pass.
    final flatWeights = <Float64List>[];
    var inSize = manifest.inputSize;
    for (final layer in manifest.encoderLayers) {
      final units = layer.units;
      final buf = Float64List(inSize * units);
      for (var i = 0; i < inSize; i++) {
        final row = layer.weights[i];
        final base = i * units;
        for (var j = 0; j < units; j++) {
          buf[base + j] = row[j];
        }
      }
      flatWeights.add(buf);
      inSize = units;
    }

    final customTags = <String>{};
    final metaTags = manifest.metadata['oneShotSourceTags'];
    if (metaTags is List) {
      for (final tag in metaTags) {
        customTags.add(tag.toString().trim().toLowerCase());
      }
    }

    _manifest = manifest;
    _unitPrototypes = unitProtos;
    _flatLayerWeights = flatWeights;
    _customOneShotTags = customTags;
    _errorMessage = null;
    _availability = IslModelAvailability.available;
  }

  /// Standardizes [rawFeatures] with `(x - mean) / std`, runs the encoder
  /// layers, and returns an L2-normalized embedding vector of length
  /// [IslPrototypeManifest.embeddingDim].
  List<double> encode(List<double> rawFeatures) {
    final loaded = _manifest;
    final flatWeights = _flatLayerWeights;
    if (loaded == null ||
        flatWeights == null ||
        _availability != IslModelAvailability.available) {
      throw StateError('ISL prototype model is not loaded.');
    }
    return _encodeToFloat64(rawFeatures, loaded, flatWeights);
  }

  Float64List _encodeToFloat64(
    List<double> rawFeatures,
    IslPrototypeManifest loaded,
    List<Float64List> flatWeights,
  ) {
    if (rawFeatures.length != loaded.inputSize) {
      throw ManifestFormatException(
        'expected ${loaded.inputSize} features, got ${rawFeatures.length}',
      );
    }
    for (final value in rawFeatures) {
      if (!value.isFinite) {
        throw const ManifestFormatException('feature vector contains NaN or infinity');
      }
    }

    var current = Float64List(loaded.inputSize);
    if (loaded.mean.isEmpty) {
      for (var i = 0; i < rawFeatures.length; i++) {
        current[i] = rawFeatures[i];
      }
    } else {
      final mean = loaded.mean;
      final std = loaded.standardDeviation;
      for (var i = 0; i < rawFeatures.length; i++) {
        current[i] = (rawFeatures[i] - mean[i]) / std[i];
      }
    }

    for (var layerIdx = 0; layerIdx < loaded.encoderLayers.length; layerIdx++) {
      final layer = loaded.encoderLayers[layerIdx];
      final weights = flatWeights[layerIdx];
      final units = layer.units;
      final next = Float64List(units);
      for (var j = 0; j < units; j++) {
        next[j] = layer.biases[j];
      }

      for (var i = 0; i < current.length; i++) {
        final x = current[i];
        if (x == 0.0) continue;
        final base = i * units;
        for (var j = 0; j < units; j++) {
          next[j] += x * weights[base + j];
        }
      }

      _applyActivationInPlace(layer.activation, next);
      current = next;
    }

    var normSq = 0.0;
    for (var i = 0; i < current.length; i++) {
      final v = current[i];
      normSq += v * v;
    }
    if (normSq > 0.0) {
      final invNorm = 1.0 / math.sqrt(normSq);
      for (var i = 0; i < current.length; i++) {
        current[i] *= invNorm;
      }
    }
    return current;
  }

  static void _applyActivationInPlace(String activation, Float64List z) {
    switch (activation) {
      case 'relu':
        for (var i = 0; i < z.length; i++) {
          if (z[i] < 0.0) z[i] = 0.0;
        }
        return;
      case 'linear':
        return;
      case 'sigmoid':
        for (var i = 0; i < z.length; i++) {
          z[i] = 1.0 / (1.0 + math.exp(-z[i]));
        }
        return;
      case 'tanh':
        for (var i = 0; i < z.length; i++) {
          final v = z[i];
          if (v >= 20.0) {
            z[i] = 1.0;
          } else if (v <= -20.0) {
            z[i] = -1.0;
          } else {
            final e2 = math.exp(2.0 * v);
            z[i] = (e2 - 1.0) / (e2 + 1.0);
          }
        }
        return;
    }
    throw ManifestFormatException('unsupported encoder activation: $activation');
  }

  /// Encodes [sequence] and retrieves Top-K cosine similarity matches from the
  /// loaded prototype bank.
  ///
  /// Returns `null` when the service is unavailable or the flattened [sequence]
  /// does not match [IslPrototypeManifest.inputSize].
  IslPrototypePrediction? classify(
    TemporalSequenceResult sequence, {
    int topK = 3,
    double threshold = 0.55,
  }) {
    final loaded = _manifest;
    if (!isAvailable || loaded == null) {
      return null;
    }
    var flatLength = 0;
    for (final frame in sequence.frames) {
      flatLength += frame.length;
    }
    if (flatLength != loaded.inputSize) {
      return null;
    }

    final flat = Float64List(flatLength);
    var offset = 0;
    for (final frame in sequence.frames) {
      for (var i = 0; i < frame.length; i++) {
        flat[offset++] = frame[i];
      }
    }
    return classifyFeatures(flat, topK: topK, threshold: threshold);
  }

  /// Encodes a pre-flattened [rawFeatures] vector and retrieves Top-K cosine
  /// similarity matches from the loaded prototype bank.
  IslPrototypePrediction? classifyFeatures(
    List<double> rawFeatures, {
    int topK = 3,
    double threshold = 0.55,
  }) {
    if (topK <= 0) {
      throw ArgumentError.value(topK, 'topK', 'must be positive');
    }
    if (!threshold.isFinite || threshold < -1.0 || threshold > 1.0) {
      throw ArgumentError.value(threshold, 'threshold', 'must be in [-1, 1]');
    }

    final loaded = _manifest;
    final unitProtos = _unitPrototypes;
    final flatWeights = _flatLayerWeights;
    if (!isAvailable ||
        loaded == null ||
        unitProtos == null ||
        flatWeights == null ||
        rawFeatures.length != loaded.inputSize) {
      return null;
    }

    final stopwatch = Stopwatch()..start();
    final embedding64 = _encodeToFloat64(rawFeatures, loaded, flatWeights);
    final dim = loaded.embeddingDim;
    final count = loaded.prototypeCount;

    if (count == 0) {
      stopwatch.stop();
      return IslPrototypePrediction(
        matches: const [],
        topMatch: null,
        unknown: true,
        threshold: threshold,
        prototypeCount: 0,
        latencyMs: stopwatch.elapsedMicroseconds / 1000.0,
      );
    }

    // Float32 query copy enables tight typed-list arithmetic with unitProtos.
    final query = Float32List(dim);
    for (var d = 0; d < dim; d++) {
      query[d] = embedding64[d];
    }

    final k = math.min(topK, count);
    final topIndices = Int32List(k);
    final topScores = Float64List(k);
    var filled = 0;

    var protoOffset = 0;
    for (var p = 0; p < count; p++) {
      var dot = 0.0;
      for (var d = 0; d < dim; d++) {
        dot += query[d] * unitProtos[protoOffset + d];
      }
      protoOffset += dim;

      if (filled < k || dot > topScores[filled - 1]) {
        var insertAt = filled < k ? filled : k - 1;
        while (insertAt > 0 && dot > topScores[insertAt - 1]) {
          if (insertAt < k) {
            topScores[insertAt] = topScores[insertAt - 1];
            topIndices[insertAt] = topIndices[insertAt - 1];
          }
          insertAt--;
        }
        topScores[insertAt] = dot;
        topIndices[insertAt] = p;
        if (filled < k) {
          filled++;
        }
      }
    }

    final matches = <IslPrototypeMatch>[
      for (var i = 0; i < filled; i++)
        _buildMatch(loaded, topIndices[i], topScores[i]),
    ];

    stopwatch.stop();
    final topMatch = matches.isNotEmpty ? matches.first : null;
    final unknown = topMatch == null || topMatch.similarity < threshold;
    return IslPrototypePrediction(
      matches: List<IslPrototypeMatch>.unmodifiable(matches),
      topMatch: topMatch,
      unknown: unknown,
      threshold: threshold,
      prototypeCount: count,
      latencyMs: stopwatch.elapsedMicroseconds / 1000.0,
    );
  }

  IslPrototypeMatch _buildMatch(
    IslPrototypeManifest manifest,
    int index,
    double similarity,
  ) {
    final sourceTag = manifest.sourceTags[index];
    return IslPrototypeMatch(
      label: manifest.labels[index],
      similarity: similarity,
      sourceTag: sourceTag,
      isOneShotDictionaryEntry: isOneShotSourceTag(
        sourceTag,
        customTags: _customOneShotTags,
      ),
    );
  }

  /// Returns `true` when [sourceTag] identifies a one-shot dictionary entry.
  static bool isOneShotSourceTag(
    String sourceTag, {
    Set<String>? customTags,
  }) {
    final normalized = sourceTag.trim().toLowerCase();
    if (customTags != null && customTags.contains(normalized)) {
      return true;
    }
    return normalized.contains('dictionary') ||
        normalized.contains('one_shot') ||
        normalized.contains('oneshot') ||
        normalized.contains('1shot') ||
        normalized == 'dict' ||
        normalized.endsWith('_dict') ||
        normalized.startsWith('dict_');
  }

  /// Builds a valid [IslPrototypeManifest] from raw prototype vectors (row-major
  /// `[prototypeCount][embeddingDim]`) by encoding them as little-endian
  /// IEEE-754 `float16` base64 and parsing through the real JSON loader path.
  @visibleForTesting
  static IslPrototypeManifest buildTestManifest({
    String modelVersion = 'isl-proto-test-v1',
    int inputSize = defaultInputSize,
    int embeddingDim = defaultEmbeddingDim,
    List<double>? mean,
    List<double>? std,
    required List<Map<String, dynamic>> encoderLayers,
    required List<String> labels,
    required List<String> sourceTags,
    required List<List<double>> prototypes,
    Map<String, dynamic> metadata = const {},
  }) {
    final payload = buildTestManifestJson(
      modelVersion: modelVersion,
      inputSize: inputSize,
      embeddingDim: embeddingDim,
      mean: mean,
      std: std,
      encoderLayers: encoderLayers,
      labels: labels,
      sourceTags: sourceTags,
      prototypes: prototypes,
      metadata: metadata,
    );
    return IslPrototypeManifest.fromJson(payload);
  }

  /// Builds a JSON-serializable map matching `isl-proto-10k-v1` schema.
  @visibleForTesting
  static Map<String, dynamic> buildTestManifestJson({
    String modelVersion = 'isl-proto-test-v1',
    int inputSize = defaultInputSize,
    int embeddingDim = defaultEmbeddingDim,
    List<double>? mean,
    List<double>? std,
    required List<Map<String, dynamic>> encoderLayers,
    required List<String> labels,
    required List<String> sourceTags,
    required List<List<double>> prototypes,
    Map<String, dynamic> metadata = const {},
  }) {
    final count = prototypes.length;
    final bytes = Uint8List(count * embeddingDim * 2);
    var byteIdx = 0;
    for (var p = 0; p < count; p++) {
      final row = prototypes[p];
      if (row.length != embeddingDim) {
        throw ArgumentError(
          'prototype[$p] length ${row.length} != embeddingDim $embeddingDim',
        );
      }
      for (var d = 0; d < embeddingDim; d++) {
        final bits = encodeFloat16(row[d]);
        bytes[byteIdx++] = bits & 0xFF;
        bytes[byteIdx++] = (bits >> 8) & 0xFF;
      }
    }

    return <String, dynamic>{
      'formatVersion': 1,
      'modelVersion': modelVersion,
      'inputSize': inputSize,
      'embeddingDim': embeddingDim,
      'normalization': <String, dynamic>{
        'mean': mean ?? List<double>.filled(inputSize, 0.0),
        'std': std ?? List<double>.filled(inputSize, 1.0),
      },
      'encoderLayers': encoderLayers,
      'labels': labels,
      'sourceTags': sourceTags,
      'prototypeCount': count,
      'prototypesB64': base64Encode(bytes),
      'metadata': metadata,
    };
  }
}
