import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../gesturemind/data/isl_prototype_service.dart' show decodeFloat16;

/// On-device open-vocabulary vision embedding service (e.g. MobileCLIP-S2).
abstract class OpenVocabEmbeddingService {
  Future<void> initialize();
  Future<List<double>?> embedFile(String imagePath);
  Future<List<double>?> embedYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  });
  Future<void> dispose();
}

/// MethodChannel client for native MobileCLIP TFLite inference on Android.
///
/// Gracefully degrades to `null` when the native channel or model asset is
/// unavailable or unbundled (for example in unit tests or desktop builds).
class MethodChannelOpenVocabService implements OpenVocabEmbeddingService {
  MethodChannelOpenVocabService({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.neurosense.neurosense_x/mobileclip';

  final MethodChannel _channel;
  bool _initialized = false;
  bool _available = false;

  bool get isAvailable => _available;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final result = await _channel.invokeMethod<dynamic>('initialize');
      _available = result != false;
    } on MissingPluginException {
      _available = false;
    } on PlatformException {
      _available = false;
    } catch (_) {
      _available = false;
    }
  }

  @override
  Future<List<double>?> embedFile(String imagePath) async {
    if (!_initialized) {
      await initialize();
    }
    if (!_available || imagePath.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'embedFile',
        <String, dynamic>{'path': imagePath},
      );
      return _parseEmbedding(raw);
    } on MissingPluginException {
      _available = false;
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<double>?> embedYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    if (!_available) return null;

    final Map<String, dynamic> args;
    if (image.format.group == ImageFormatGroup.yuv420 &&
        image.planes.length >= 3) {
      final planes = image.planes;
      args = <String, dynamic>{
        'format': 'yuv420',
        'width': image.width,
        'height': image.height,
        'yPlane': planes[0].bytes,
        'uPlane': planes[1].bytes,
        'vPlane': planes[2].bytes,
        'yRowStride': planes[0].bytesPerRow,
        'uvRowStride': planes[1].bytesPerRow,
        'vRowStride': planes[2].bytesPerRow,
        'yPixelStride': planes[0].bytesPerPixel ?? 1,
        'uvPixelStride': planes[1].bytesPerPixel ?? 1,
        'vPixelStride': planes[2].bytesPerPixel ?? 1,
        'rotationDegrees': rotationDegrees,
        'mirror': mirror,
      };
    } else if (image.format.group == ImageFormatGroup.bgra8888 &&
        image.planes.isNotEmpty) {
      final plane = image.planes.first;
      args = <String, dynamic>{
        'format': 'bgra8888',
        'width': image.width,
        'height': image.height,
        'bytes': plane.bytes,
        'bytesPerRow': plane.bytesPerRow,
        'rotationDegrees': rotationDegrees,
        'mirror': mirror,
      };
    } else {
      return null;
    }

    try {
      final raw = await _channel.invokeMethod<dynamic>('embedYuvFrame', args);
      return _parseEmbedding(raw);
    } on MissingPluginException {
      _available = false;
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    final wasAvailable = _available;
    _initialized = false;
    _available = false;
    if (!wasAvailable) return;
    try {
      await _channel.invokeMethod<void>('dispose');
    } catch (_) {
      // Best-effort native cleanup.
    }
  }

  static List<double>? _parseEmbedding(dynamic raw) {
    if (raw is! List) return null;
    if (raw.isEmpty) return null;
    final out = <double>[];
    for (final item in raw) {
      if (item is! num) return null;
      final value = item.toDouble();
      if (!value.isFinite) return null;
      out.add(value);
    }
    return l2Normalize(out);
  }
}

/// A single open-vocabulary or user-taught personal object match.
class OpenVocabMatch {
  const OpenVocabMatch({
    required this.label,
    required this.similarity,
    required this.confidence,
    required this.source,
    this.personalId,
  });

  final String label;
  final double similarity;
  final double confidence;

  /// `'personal'` for user-taught items or `'open_vocab'` for vocabulary matches.
  final String source;
  final String? personalId;

  bool get isPersonal => source == 'personal';
}

/// User-taught personal object prototype persisted locally.
class PersonalObjectEntry {
  const PersonalObjectEntry({
    required this.id,
    required this.label,
    required this.embedding,
    this.createdAt,
  });

  final String id;
  final String label;
  final List<double> embedding;
  final DateTime? createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'embedding': embedding,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };

  static PersonalObjectEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = map['id']?.toString().trim() ?? '';
    final label = map['label']?.toString().trim() ?? '';
    final embRaw = map['embedding'];
    if (id.isEmpty || label.isEmpty || embRaw is! List || embRaw.isEmpty) {
      return null;
    }
    final emb = <double>[];
    for (final v in embRaw) {
      if (v is! num) return null;
      final d = v.toDouble();
      if (!d.isFinite) return null;
      emb.add(d);
    }
    final normalized = l2Normalize(emb);
    if (normalized == null) return null;
    final createdAtRaw = map['createdAt']?.toString();
    final createdAt =
        createdAtRaw != null ? DateTime.tryParse(createdAtRaw) : null;
    return PersonalObjectEntry(
      id: id,
      label: label,
      embedding: normalized,
      createdAt: createdAt,
    );
  }
}

/// Local storage interface for personal taught objects.
abstract class PersonalObjectMemoryStore {
  Future<List<PersonalObjectEntry>> load();
  Future<void> save(List<PersonalObjectEntry> items);
}

/// [SharedPreferences]-backed personal object prototype store.
class PreferencesPersonalObjectStore implements PersonalObjectMemoryStore {
  PreferencesPersonalObjectStore([this._prefs]);

  static const String storageKey = 'mindpicture_personal_objects_v1';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _resolvePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  @override
  Future<List<PersonalObjectEntry>> load() async {
    try {
      final prefs = await _resolvePrefs();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final items = <PersonalObjectEntry>[];
      for (final entry in decoded) {
        final parsed = PersonalObjectEntry.fromJson(entry);
        if (parsed != null) items.add(parsed);
      }
      return List<PersonalObjectEntry>.unmodifiable(items);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> save(List<PersonalObjectEntry> items) async {
    final prefs = await _resolvePrefs();
    final encoded = jsonEncode([for (final item in items) item.toJson()]);
    await prefs.setString(storageKey, encoded);
  }
}

/// In-memory [PersonalObjectMemoryStore] for deterministic unit and widget tests.
class InMemoryPersonalObjectStore implements PersonalObjectMemoryStore {
  InMemoryPersonalObjectStore([List<PersonalObjectEntry> initial = const []])
      : _items = List<PersonalObjectEntry>.from(initial);

  List<PersonalObjectEntry> _items;

  @override
  Future<List<PersonalObjectEntry>> load() async =>
      List<PersonalObjectEntry>.unmodifiable(_items);

  @override
  Future<void> save(List<PersonalObjectEntry> items) async {
    _items = List<PersonalObjectEntry>.from(items);
  }
}

/// L2-normalizes [vector], returning `null` if empty, non-finite, or zero-norm.
List<double>? l2Normalize(List<double> vector) {
  if (vector.isEmpty) return null;
  var normSq = 0.0;
  for (final v in vector) {
    if (!v.isFinite) return null;
    normSq += v * v;
  }
  if (normSq <= 0.0) return null;
  final invNorm = 1.0 / math.sqrt(normSq);
  return List<double>.unmodifiable([for (final v in vector) v * invNorm]);
}

/// Pre-decoded open-vocabulary text embedding index for MobileCLIP retrieval.
class OpenVocabIndex {
  OpenVocabIndex({
    required List<String> labels,
    required this.embeddingDim,
    required Float32List unitEmbeddings,
  }) : labels = List<String>.unmodifiable(labels),
       _unitEmbeddings = unitEmbeddings {
    if (embeddingDim <= 0) {
      throw ArgumentError.value(embeddingDim, 'embeddingDim', 'must be > 0');
    }
    if (unitEmbeddings.length != labels.length * embeddingDim) {
      throw ArgumentError(
        'unitEmbeddings length (${unitEmbeddings.length}) must equal '
        'labels.length * embeddingDim (${labels.length * embeddingDim})',
      );
    }
  }

  /// Empty fallback index used when the open-vocab asset is not bundled yet,
  /// allowing personal taught items to still be matched cleanly.
  factory OpenVocabIndex.empty({int embeddingDim = 512}) => OpenVocabIndex(
        labels: const [],
        embeddingDim: embeddingDim,
        unitEmbeddings: Float32List(0),
      );

  static const String defaultAssetPath =
      'assets/models/mindpicture_vocab_index_v1.json';
  static const double defaultMinSimilarity = 0.19;
  static const double defaultMinPersonalSimilarity = 0.72;
  static const double softmaxTemperature = 35.0;

  final List<String> labels;
  final int embeddingDim;
  final Float32List _unitEmbeddings;

  int get labelCount => labels.length;
  bool get isEmpty => labels.isEmpty;

  /// Loads `mindpicture_vocab_index_v1.json` safely, returning `null` if missing
  /// or malformed so missing assets never crash MindPicture.
  static Future<OpenVocabIndex?> loadAsset({
    String assetPath = defaultAssetPath,
    Future<String?> Function(String path)? assetLoader,
  }) async {
    try {
      final raw = assetLoader != null
          ? await assetLoader(assetPath)
          : await _defaultAssetLoader(assetPath);
      if (raw == null || raw.trim().isEmpty) return null;
      return fromJsonString(raw);
    } catch (_) {
      return null;
    }
  }

  /// Loads and merges multiple vocab index shards.
  ///
  /// This supports "lakhs of objects" scale by allowing the large text-embedding
  /// index to be split into multiple JSON assets/files (generated from Colab).
  /// Missing/malformed shards are skipped safely.
  static Future<OpenVocabIndex?> loadMergedAssets({
    List<String> assetPaths = const [defaultAssetPath],
    Future<String?> Function(String path)? assetLoader,
  }) async {
    final indexes = <OpenVocabIndex>[];
    for (final path in assetPaths) {
      final idx = await loadAsset(assetPath: path, assetLoader: assetLoader);
      if (idx != null && !idx.isEmpty) indexes.add(idx);
    }
    if (indexes.isEmpty) return null;
    if (indexes.length == 1) return indexes.first;
    return merge(indexes);
  }

  /// Merges multiple indexes (same embedding dim) into one.
  static OpenVocabIndex merge(List<OpenVocabIndex> indexes) {
    if (indexes.isEmpty) return OpenVocabIndex.empty();
    final dim = indexes.first.embeddingDim;
    final labels = <String>[];
    final vecs = <double>[];
    final seen = <String>{};
    for (final idx in indexes) {
      if (idx.embeddingDim != dim) continue;
      for (var i = 0; i < idx.labels.length; i++) {
        final label = idx.labels[i].trim();
        if (label.isEmpty) continue;
        final key = label.toLowerCase();
        if (!seen.add(key)) continue;
        labels.add(label);
        final off = i * dim;
        for (var d = 0; d < dim; d++) {
          vecs.add(idx._unitEmbeddings[off + d]);
        }
      }
    }
    return OpenVocabIndex(
      labels: labels,
      embeddingDim: dim,
      unitEmbeddings: Float32List.fromList(vecs),
    );
  }

  /// Default loader: loads bundled asset(s) + optional on-device Colab export.
  /// Supports "lakhs of objects" by merging shard files when present.
  static Future<OpenVocabIndex?> loadDefault() async {
    const candidates = <String>[
      defaultAssetPath,
      'assets/models/mindpicture_vocab_index_v1_part1.json',
      'assets/models/mindpicture_vocab_index_v1_part2.json',
      'assets/models/mindpicture_vocab_index_v1_part3.json',
      'assets/models/mindpicture_vocab_index_v1_part4.json',
      'assets/models/mindpicture_vocab_index_v2.json',
      'assets/models/mindpicture_vocab_index_large.json',
    ];
    final merged = await loadMergedAssets(assetPaths: candidates);
    // Optional large index exported by Colab and placed on device storage.
    final external = await loadFromFilePaths(const [
      '/sdcard/Download/mindpicture_vocab_index_large.json',
      '/sdcard/Download/mindpicture_vocab_index_v1.json',
      '/storage/emulated/0/Download/mindpicture_vocab_index_large.json',
    ]);
    if (merged == null) return external;
    if (external == null) return merged;
    return merge([merged, external]);
  }

  /// Attempts to load extra vocab index shards from common on-device paths
  /// (e.g. downloaded Colab-generated index). Safe no-op when absent.
  static Future<OpenVocabIndex?> loadFromFilePaths(List<String> paths) async {
    final indexes = <OpenVocabIndex>[];
    for (final path in paths) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final raw = await file.readAsString();
        if (raw.trim().isEmpty) continue;
        final idx = fromJsonString(raw);
        if (!idx.isEmpty) indexes.add(idx);
      } catch (_) {
        // ignore malformed/missing optional file
      }
    }
    if (indexes.isEmpty) return null;
    if (indexes.length == 1) return indexes.first;
    return merge(indexes);
  }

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

  static OpenVocabIndex fromJsonString(String source) {
    final decoded = jsonDecode(source);
    return fromJson(decoded);
  }

  static OpenVocabIndex fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('OpenVocabIndex root must be an object');
    }
    final root = Map<String, dynamic>.from(json);
    final rawLabels = root['labels'];
    if (rawLabels is! List) {
      throw const FormatException('OpenVocabIndex labels must be a list');
    }
    final labels = <String>[
      for (final item in rawLabels) item.toString(),
    ];

    final dimRaw = root['embedding_dim'] ?? root['embeddingDim'];
    if (dimRaw is! int || dimRaw <= 0) {
      throw const FormatException(
        'OpenVocabIndex embedding_dim must be a positive int',
      );
    }

    final b64Raw = root['embeddings_f16_b64'] ?? root['embeddingsF16B64'];
    if (b64Raw is! String) {
      throw const FormatException(
        'OpenVocabIndex embeddings_f16_b64 must be a base64 string',
      );
    }

    final rawBytes = base64Decode(b64Raw);
    final expectedElements = labels.length * dimRaw;
    final expectedBytes = expectedElements * 2;
    if (rawBytes.length != expectedBytes) {
      throw FormatException(
        'OpenVocabIndex decoded ${rawBytes.length} bytes, expected $expectedBytes',
      );
    }

    final unitEmbeddings = Float32List(expectedElements);
    for (var i = 0; i < labels.length; i++) {
      final rowOffset = i * dimRaw;
      var normSq = 0.0;
      for (var d = 0; d < dimRaw; d++) {
        final idx = rowOffset + d;
        final bits = rawBytes[idx * 2] | (rawBytes[idx * 2 + 1] << 8);
        final decoded = decodeFloat16(bits);
        if (!decoded.isFinite) {
          throw FormatException(
            'OpenVocabIndex contains non-finite float16 at index $idx',
          );
        }
        unitEmbeddings[idx] = decoded;
        normSq += decoded * decoded;
      }
      if (normSq > 0.0) {
        final invNorm = 1.0 / math.sqrt(normSq);
        for (var d = 0; d < dimRaw; d++) {
          unitEmbeddings[rowOffset + d] *= invNorm;
        }
      }
    }

    return OpenVocabIndex(
      labels: labels,
      embeddingDim: dimRaw,
      unitEmbeddings: unitEmbeddings,
    );
  }

  /// Matches [imageEmbedding] against [personalItems] first (if cosine >=
  /// [minPersonalSimilarity]), then against the open-vocabulary text index
  /// gated by [minSimilarity] with calibrated softmax over top logits.
  List<OpenVocabMatch> match(
    List<double> imageEmbedding, {
    List<PersonalObjectEntry> personalItems = const [],
    int topK = 5,
    double minSimilarity = defaultMinSimilarity,
    double minPersonalSimilarity = defaultMinPersonalSimilarity,
  }) {
    if (topK <= 0 || imageEmbedding.isEmpty) return const [];
    final unitQuery = l2Normalize(imageEmbedding);
    if (unitQuery == null) return const [];

    final dim = unitQuery.length;
    final matches = <OpenVocabMatch>[];
    final seenPersonalLabels = <String>{};

    // 1. Prioritize personal taught items above minPersonalSimilarity.
    if (personalItems.isNotEmpty) {
      final personalHits = <OpenVocabMatch>[];
      for (final item in personalItems) {
        if (item.embedding.length != dim) continue;
        var dot = 0.0;
        for (var d = 0; d < dim; d++) {
          dot += unitQuery[d] * item.embedding[d];
        }
        if (dot.isFinite && dot >= minPersonalSimilarity) {
          personalHits.add(
            OpenVocabMatch(
              label: item.label,
              similarity: dot,
              confidence: dot.clamp(0.0, 1.0),
              source: 'personal',
              personalId: item.id,
            ),
          );
        }
      }
      personalHits.sort((a, b) => b.similarity.compareTo(a.similarity));
      for (final hit in personalHits) {
        if (matches.length >= topK) break;
        final normalizedLabel = hit.label.trim().toLowerCase();
        if (seenPersonalLabels.add(normalizedLabel)) {
          matches.add(hit);
        }
      }
    }

    if (matches.length >= topK || labels.isEmpty || dim != embeddingDim) {
      return List<OpenVocabMatch>.unmodifiable(matches);
    }

    // 2. Retrieve top open-vocab candidates by cosine similarity.
    final query = Float32List(dim);
    for (var d = 0; d < dim; d++) {
      query[d] = unitQuery[d];
    }

    final logitPoolSize = math.min(labels.length, math.max(topK, 5));
    final topIndices = Int32List(logitPoolSize);
    final topSims = Float64List(logitPoolSize);
    var filled = 0;

    var rowOffset = 0;
    for (var i = 0; i < labels.length; i++) {
      var dot = 0.0;
      for (var d = 0; d < dim; d++) {
        dot += query[d] * _unitEmbeddings[rowOffset + d];
      }
      rowOffset += dim;
      if (!dot.isFinite) continue;

      if (filled < logitPoolSize) {
        var pos = filled;
        while (pos > 0 && dot > topSims[pos - 1]) {
          topSims[pos] = topSims[pos - 1];
          topIndices[pos] = topIndices[pos - 1];
          pos--;
        }
        topSims[pos] = dot;
        topIndices[pos] = i;
        filled++;
      } else if (dot > topSims[filled - 1]) {
        var pos = filled - 1;
        while (pos > 0 && dot > topSims[pos - 1]) {
          topSims[pos] = topSims[pos - 1];
          topIndices[pos] = topIndices[pos - 1];
          pos--;
        }
        topSims[pos] = dot;
        topIndices[pos] = i;
      }
    }

    if (filled == 0 || topSims[0] < minSimilarity) {
      return List<OpenVocabMatch>.unmodifiable(matches);
    }

    final maxSim = topSims[0];
    final weights = Float64List(filled);
    var weightSum = 0.0;
    for (var i = 0; i < filled; i++) {
      final w = math.exp((topSims[i] - maxSim) * softmaxTemperature);
      weights[i] = w;
      weightSum += w;
    }

    for (var i = 0; i < filled && matches.length < topK; i++) {
      final sim = topSims[i];
      if (sim < minSimilarity) break;
      final label = labels[topIndices[i]];
      if (seenPersonalLabels.contains(label.trim().toLowerCase())) continue;
      final confidence = weightSum > 0.0
          ? (weights[i] / weightSum).clamp(0.0, 1.0)
          : sim.clamp(0.0, 1.0);
      matches.add(
        OpenVocabMatch(
          label: label,
          similarity: sim,
          confidence: confidence,
          source: 'open_vocab',
        ),
      );
    }

    return List<OpenVocabMatch>.unmodifiable(matches);
  }
}
