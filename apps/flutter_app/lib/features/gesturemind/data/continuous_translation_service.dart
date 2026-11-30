import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'isl_inference_service.dart';
import 'isl_prototype_service.dart' show decodeFloat16;

/// Visual & semantic state of the live English subtitle panel.
enum SubtitleStatus {
  unavailable,
  idle,
  partial,
  finalized,
  uncertain,
  userCorrected,
  confirmed,
}

/// Provenance tag distinguishing genuine model outputs, user edits, and
/// limited-vocabulary experimental sign sequences.
enum TranslationProvenance {
  modelUnavailable,
  continuousModelTranslation,
  cloudInterpretation,
  experimentalSignSequence,
  userCorrected,
  userConfirmed,
}

@immutable
class LiveSubtitleState {
  const LiveSubtitleState({
    this.status = SubtitleStatus.idle,
    this.provenance = TranslationProvenance.modelUnavailable,
    this.englishText = '',
    this.signTokens = const [],
    this.confidence = 0.0,
    this.utteranceId = 0,
    this.modelVersion,
    this.statusDetail,
  });

  final SubtitleStatus status;
  final TranslationProvenance provenance;
  final String englishText;
  final List<String> signTokens;
  final double confidence;
  final int utteranceId;
  final String? modelVersion;
  final String? statusDetail;

  bool get hasText => englishText.trim().isNotEmpty;
  bool get isSpeakable => hasText && status == SubtitleStatus.confirmed;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LiveSubtitleState &&
            other.status == status &&
            other.provenance == provenance &&
            other.englishText == englishText &&
            listEquals(other.signTokens, signTokens) &&
            other.confidence == confidence &&
            other.utteranceId == utteranceId &&
            other.modelVersion == modelVersion &&
            other.statusDetail == statusDetail);
  }

  @override
  int get hashCode => Object.hash(
        status,
        provenance,
        englishText,
        Object.hashAll(signTokens),
        confidence,
        utteranceId,
        modelVersion,
        statusDetail,
      );
}

@immutable
class ConversationTranscriptEntry {
  const ConversationTranscriptEntry({
    required this.id,
    required this.englishText,
    required this.signTokens,
    required this.timestamp,
    required this.provenance,
    this.confirmed = false,
    this.edited = false,
    this.modelVersion,
  });

  final String id;
  final String englishText;
  final List<String> signTokens;
  final DateTime timestamp;
  final TranslationProvenance provenance;
  final bool confirmed;
  final bool edited;
  final String? modelVersion;

  ConversationTranscriptEntry copyWith({
    String? englishText,
    bool? confirmed,
    bool? edited,
    TranslationProvenance? provenance,
  }) {
    return ConversationTranscriptEntry(
      id: id,
      englishText: englishText ?? this.englishText,
      signTokens: signTokens,
      timestamp: timestamp,
      provenance: provenance ?? this.provenance,
      confirmed: confirmed ?? this.confirmed,
      edited: edited ?? this.edited,
      modelVersion: modelVersion,
    );
  }
}

/// Output of a continuous ISL-to-English translation model or guarded validator.
@immutable
class ContinuousTranslationResult {
  const ContinuousTranslationResult({
    required this.englishText,
    required this.signTokens,
    required this.confidence,
    required this.isUncertain,
    required this.isPartial,
    required this.modelVersion,
    this.uncertaintyReason,
    this.encMean,
  });

  final String englishText;
  final List<String> signTokens;
  final double confidence;
  final bool isUncertain;
  final bool isPartial;
  final String modelVersion;
  final String? uncertaintyReason;

  /// Encoder mean embedding used by the trained OOD gate. Null for mocked
  /// backends, which are deliberately not gated.
  final List<double>? encMean;
}

/// Enforces anti-hallucination and semantic-preservation guardrails on
/// any continuous translation output before displaying or speaking it.
abstract final class TranslationSanityGuard {
  static const String uncertainFallbackMessage =
      'Translation uncertain — please repeat or clarify.';

  /// Explicit, meaning-preserving states required by the P0 safety contract.
  /// These are never replaced by a fluent guess.
  static const String waitingForSigningMessage =
      'Waiting for recognizable signing.';
  static const String partialRecognitionMessage =
      'Partial recognition — continue signing.';
  static const String unsupportedSigningMessage =
      'Unable to translate this signing reliably.';

  static final RegExp _numberPattern = RegExp(r'\b\d+(?:\.\d+)?\b');
  static const Set<String> _negationTokens = {
    'no',
    'not',
    'never',
    'none',
    "don't",
    "can't",
    'cannot',
    "won't",
    "didn't",
    "isn't",
    "aren't",
    "wasn't",
    "weren't",
    "shouldn't",
  };

  /// Validates [rawEnglish] against [sourceTokens] and [confidence].
  ///
  /// - Blocks empty/whitespace outputs, fallback messages, and low-confidence guesses.
  /// - Preserves negation: if [sourceTokens] contains an explicit negation marker
  ///   (`NO`, `NOT`, `NEVER`) and [rawEnglish] omits all negation markers, flags
  ///   the translation as uncertain rather than inverting meaning.
  /// - Preserves numbers: if [sourceTokens] contains explicit digits, verifies
  ///   those digits were not dropped or silently altered.
  static ContinuousTranslationResult validate({
    required String rawEnglish,
    required List<String> sourceTokens,
    required double confidence,
    required double threshold,
    required bool isPartial,
    required String modelVersion,
  }) {
    final cleaned = rawEnglish.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty || cleaned == uncertainFallbackMessage) {
      return ContinuousTranslationResult(
        englishText: uncertainFallbackMessage,
        signTokens: sourceTokens,
        confidence: confidence.isFinite ? confidence : 0.0,
        isUncertain: true,
        isPartial: isPartial,
        modelVersion: modelVersion,
        uncertaintyReason: cleaned.isEmpty ? 'empty_output' : 'uncertain_output',
      );
    }

    if (!confidence.isFinite || confidence < threshold) {
      return ContinuousTranslationResult(
        englishText: uncertainFallbackMessage,
        signTokens: sourceTokens,
        confidence: confidence.isFinite ? confidence : 0.0,
        isUncertain: true,
        isPartial: isPartial,
        modelVersion: modelVersion,
        uncertaintyReason: 'below_confidence_threshold',
      );
    }

    final lowerTokens = sourceTokens.map((t) => t.trim().toLowerCase()).toList();
    final englishLower = cleaned.toLowerCase();

    final sourceHasNegation = lowerTokens.any(
      (t) => _negationTokens.contains(t) || t.contains('_not'),
    );
    if (sourceHasNegation) {
      final englishHasNegation = _negationTokens.any(
        (neg) => RegExp('\\b${RegExp.escape(neg)}\\b').hasMatch(englishLower),
      );
      if (!englishHasNegation) {
        return ContinuousTranslationResult(
          englishText: uncertainFallbackMessage,
          signTokens: sourceTokens,
          confidence: confidence,
          isUncertain: true,
          isPartial: isPartial,
          modelVersion: modelVersion,
          uncertaintyReason: 'negation_mismatch',
        );
      }
    }

    final sourceNumbers = <String>[
      for (final token in lowerTokens)
        for (final match in _numberPattern.allMatches(token)) match.group(0)!,
    ];
    if (sourceNumbers.isNotEmpty) {
      final englishNumbers = <String>{
        for (final match in _numberPattern.allMatches(englishLower))
          match.group(0)!,
      };
      for (final numStr in sourceNumbers) {
        if (!englishNumbers.contains(numStr)) {
          return ContinuousTranslationResult(
            englishText: uncertainFallbackMessage,
            signTokens: sourceTokens,
            confidence: confidence,
            isUncertain: true,
            isPartial: isPartial,
            modelVersion: modelVersion,
            uncertaintyReason: 'number_mismatch',
          );
        }
      }
    }

    return ContinuousTranslationResult(
      englishText: cleaned,
      signTokens: List<String>.unmodifiable(sourceTokens),
      confidence: confidence.clamp(0.0, 1.0),
      isUncertain: false,
      isPartial: isPartial,
      modelVersion: modelVersion,
    );
  }
}

/// Abstract continuous ISL-to-English translator runtime interface.
abstract class ContinuousTranslationBackend {
  String get modelVersion;
  List<String> get supportedDomains;
  ContinuousTranslationResult? translateSequence({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  });
}

class _WorkerTranslateRequest {
  const _WorkerTranslateRequest({
    required this.id,
    required this.sequenceFrames,
    required this.observedTokens,
    required this.isPartial,
    required this.threshold,
  });

  final int id;
  final List<List<double>> sequenceFrames;
  final List<String> observedTokens;
  final bool isPartial;
  final double threshold;
}

class _WorkerTranslateResponse {
  const _WorkerTranslateResponse({
    required this.id,
    required this.result,
  });

  final int id;
  final ContinuousTranslationResult? result;
}

void _translatorWorkerEntry(List<Object?> initArgs) {
  final replyPort = initArgs[0]! as SendPort;
  final rawJson = initArgs[1]! as String;
  final parsed = jsonDecode(rawJson) as Map<String, dynamic>;
  final backend = ContinuousNeuralTranslatorBackend.fromManifest(parsed);
  final rx = ReceivePort();
  replyPort.send(rx.sendPort);

  rx.listen((message) {
    if (message == null) {
      rx.close();
      return;
    }
    if (message is _WorkerTranslateRequest) {
      final res = backend.translateSequence(
        sequenceFrames: message.sequenceFrames,
        observedTokens: message.observedTokens,
        isPartial: message.isPartial,
        threshold: message.threshold,
      );
      replyPort.send(_WorkerTranslateResponse(id: message.id, result: res));
    }
  });
}

class _TranslatorWorker {
  _TranslatorWorker(this._rawJson);

  final String _rawJson;
  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  Future<void>? _initFuture;
  int _nextId = 0;
  final Map<int, Completer<ContinuousTranslationResult?>> _pending = {};
  bool _disposed = false;

  Future<void> _ensureStarted() {
    if (_disposed) {
      return Future.error(StateError('Translator worker disposed'));
    }
    if (_sendPort != null) return Future.value();
    final existing = _initFuture;
    if (existing != null) return existing;

    final startCompleter = Completer<void>();
    _initFuture = startCompleter.future;

    final rx = ReceivePort();
    _receivePort = rx;
    rx.listen((message) {
      if (message is SendPort) {
        _sendPort = message;
        if (!startCompleter.isCompleted) {
          startCompleter.complete();
        }
      } else if (message is _WorkerTranslateResponse) {
        final c = _pending.remove(message.id);
        c?.complete(message.result);
      }
    });

    Isolate.spawn<List<Object?>>(
      _translatorWorkerEntry,
      [rx.sendPort, _rawJson],
      debugName: 'ContinuousIslTranslatorWorker',
    ).then((iso) {
      if (_disposed) {
        iso.kill(priority: Isolate.immediate);
        return;
      }
      _isolate = iso;
    }, onError: (Object err, StackTrace st) {
      if (!startCompleter.isCompleted) {
        startCompleter.completeError(err, st);
      }
    });

    return _initFuture!;
  }

  Future<ContinuousTranslationResult?> translate({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    required double threshold,
  }) async {
    await _ensureStarted();
    final port = _sendPort;
    if (_disposed || port == null) return null;
    final id = ++_nextId;
    final completer = Completer<ContinuousTranslationResult?>();
    _pending[id] = completer;
    port.send(
      _WorkerTranslateRequest(
        id: id,
        sequenceFrames: sequenceFrames,
        observedTokens: observedTokens,
        isPartial: isPartial,
        threshold: threshold,
      ),
    );
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _sendPort?.send(null);
    } catch (_) {}
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pending.clear();
  }
}

/// Service managing the genuine continuous ISL-to-English translation model
/// (`assets/models/isl-continuous-translator-v1.json`).
///
/// When no trained continuous sentence model is bundled, [availability] reports
/// [IslModelAvailability.unavailable] honestly and never fabricates translations
/// or substitutes alphabet/HaGRIDv2 outputs.
class ContinuousIslTranslationService {
  ContinuousIslTranslationService({
    ContinuousTranslationBackend? backend,
    Future<String?> Function(String assetPath)? assetLoader,
    this.assetPath = defaultAssetPath,
  })  : _injectedBackend = backend,
        _assetLoader = assetLoader ?? _defaultAssetLoader {
    if (backend != null) {
      _backend = backend;
      _availability = IslModelAvailability.available;
    }
  }

  static const String defaultAssetPath =
      'assets/models/isl-continuous-translator-v6.json';

  /// Trained OOD/abstention head, version-locked to the translation model.
  static const String oodAssetPath =
      'assets/models/isl-continuous-translator-v6-ood.json';

  final ContinuousTranslationBackend? _injectedBackend;
  final Future<String?> Function(String assetPath) _assetLoader;
  final String assetPath;

  ContinuousTranslationBackend? _backend;
  List<double>? _oodMean;
  List<double>? _oodStd;
  List<double>? _oodWeight;
  double _oodBias = 0.0;
  double _oodThreshold = 0.88;
  String? _loadedRawJson;
  _TranslatorWorker? _worker;
  IslModelAvailability _availability = IslModelAvailability.unknown;
  String? _errorMessage;
  Future<IslModelAvailability>? _inFlightLoad;

  IslModelAvailability get availability => _availability;
  bool get isAvailable =>
      _availability == IslModelAvailability.available && _backend != null;
  bool get usesNeuralBackend => _backend is ContinuousNeuralTranslatorBackend;
  String? get modelVersion => _backend?.modelVersion;
  List<String> get supportedDomains => _backend?.supportedDomains ?? const [];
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

  Future<IslModelAvailability> load() async {
    if (_injectedBackend != null) {
      _backend = _injectedBackend;
      _availability = IslModelAvailability.available;
      _errorMessage = null;
      return _availability;
    }
    if (_availability == IslModelAvailability.available && _backend != null) {
      return _availability;
    }
    final existing = _inFlightLoad;
    if (existing != null) return existing;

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
        _backend = null;
        _loadedRawJson = null;
        _errorMessage = null;
        _availability = IslModelAvailability.unavailable;
        return _availability;
      }
      final parsed = raw.length >= 512 * 1024
          ? await compute(jsonDecode, raw)
          : jsonDecode(raw);
      if (parsed is! Map<String, dynamic>) {
        _backend = null;
        _loadedRawJson = null;
        _errorMessage = 'Continuous ISL translator manifest must be a JSON object.';
        _availability = IslModelAvailability.error;
        return _availability;
      }
      if (parsed['format_version'] ==
          ContinuousNeuralTranslatorBackend.supportedFormatVersion) {
        final neural = ContinuousNeuralTranslatorBackend.fromManifest(parsed);
        await _loadOodHead(parsed);
        _backend = neural;
        _loadedRawJson = raw;
        _errorMessage = null;
        _availability = IslModelAvailability.available;
        return _availability;
      }
      _backend = null;
      _loadedRawJson = null;
      _errorMessage =
          'Continuous ISL translation weights are not yet bundled in this build.';
      _availability = IslModelAvailability.unavailable;
      return _availability;
    } catch (error) {
      _backend = null;
      _loadedRawJson = null;
      _errorMessage = 'Failed to load continuous ISL model: $error';
      _availability = IslModelAvailability.error;
      return _availability;
    }
  }

  ContinuousTranslationResult? translate({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) {
    final backend = _backend;
    if (_availability != IslModelAvailability.available || backend == null) {
      return null;
    }
    final raw = backend.translateSequence(
      sequenceFrames: sequenceFrames,
      observedTokens: observedTokens,
      isPartial: isPartial,
      threshold: threshold,
    );
    return _applySanityGuard(raw, isPartial: isPartial, threshold: threshold);
  }

  /// Runs neural translation off the UI isolate when a bundled manifest worker is
  /// available, falling back cleanly to synchronous [translate] otherwise.
  Future<ContinuousTranslationResult?> translateAsync({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) async {
    final backend = _backend;
    if (_availability != IslModelAvailability.available || backend == null) {
      return null;
    }
    final rawJson = _loadedRawJson;
    if (backend is! ContinuousNeuralTranslatorBackend || rawJson == null) {
      return translate(
        sequenceFrames: sequenceFrames,
        observedTokens: observedTokens,
        isPartial: isPartial,
        threshold: threshold,
      );
    }
    try {
      final worker = _worker ??= _TranslatorWorker(rawJson);
      final raw = await worker.translate(
        sequenceFrames: sequenceFrames,
        observedTokens: observedTokens,
        isPartial: isPartial,
        threshold: threshold,
      );
      return _applySanityGuard(raw, isPartial: isPartial, threshold: threshold);
    } catch (_) {
      return translate(
        sequenceFrames: sequenceFrames,
        observedTokens: observedTokens,
        isPartial: isPartial,
        threshold: threshold,
      );
    }
  }

  /// Loads the trained OOD head. Strict version/schema checks mean a
  /// mismatched asset disables the gate rather than applying a wrong map.
  Future<void> _loadOodHead(Map<String, dynamic> manifest) async {
    _oodMean = null;
    _oodStd = null;
    _oodWeight = null;
    final raw = await _assetLoader(oodAssetPath);
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final o = jsonDecode(raw) as Map<String, dynamic>;
      if (o['format_version'] != 'isl-ood-logistic-v1') return;
      if (o['model_version'] != manifest['model_version']) return;
      if (o['feature_schema'] != manifest['feature_schema']) return;
      final dims = manifest['dims'] as Map<String, dynamic>?;
      final encDim = (dims?['enc_dim'] as num?)?.toInt() ?? 256;
      List<double> nums(String key) {
        final v = (o[key] as List<dynamic>).cast<num>();
        if (v.length != encDim) throw FormatException('OOD $key length mismatch');
        return v.map((x) => x.toDouble()).toList(growable: false);
      }

      _oodMean = nums('mean');
      _oodStd = nums('std');
      _oodWeight = nums('weight');
      _oodBias = (o['bias'] as num).toDouble();
      _oodThreshold = (o['threshold'] as num).toDouble();
    } catch (_) {
      _oodMean = null;
      _oodStd = null;
      _oodWeight = null;
    }
  }

  ContinuousTranslationResult? _applySanityGuard(
    ContinuousTranslationResult? raw, {
    required bool isPartial,
    required double threshold,
  }) {
    if (raw == null) return null;
    if (raw.isUncertain) return raw;

    // Trained OOD gate: reject encoder states unlike every training sentence.
    // Calibrated on held-out probes (0% in-domain false rejection, ~99% OOD
    // detection). Never applied to mocked backends without an encoder vector.
    final mean = _oodMean;
    final sd = _oodStd;
    final weight = _oodWeight;
    final emb = raw.encMean;
    if (mean != null && sd != null && weight != null && emb != null &&
        emb.length == mean.length && emb.length == sd.length &&
        emb.length == weight.length) {
      var z = _oodBias;
      for (var i = 0; i < emb.length; i++) {
        z += ((emb[i] - mean[i]) / sd[i]) * weight[i];
      }
      final oodScore = 1.0 / (1.0 + math.exp(-math.max(-30.0, math.min(30.0, z))));
      if (oodScore >= _oodThreshold) {
        return ContinuousTranslationResult(
          englishText: isPartial
              ? TranslationSanityGuard.partialRecognitionMessage
              : TranslationSanityGuard.unsupportedSigningMessage,
          signTokens: raw.signTokens,
          confidence: raw.confidence,
          isUncertain: true,
          isPartial: isPartial,
          modelVersion: raw.modelVersion,
          uncertaintyReason: 'out_of_distribution',
          encMean: emb,
        );
      }
    }

    return TranslationSanityGuard.validate(
      rawEnglish: raw.englishText,
      sourceTokens: raw.signTokens,
      confidence: raw.confidence,
      threshold: threshold,
      isPartial: isPartial,
      modelVersion: raw.modelVersion,
    );
  }

  void disposeWorker() {
    _worker?.dispose();
    _worker = null;
  }
}

class _PackedTensor {
  const _PackedTensor({
    required this.shape,
    required this.data,
  });

  final List<int> shape;
  final Float32List data;

  factory _PackedTensor.fromJson(Map<String, dynamic> json) {
    final shape = (json['shape'] as List<dynamic>)
        .map((v) => (v as num).toInt())
        .toList(growable: false);
    final dtype = json['dtype'] as String? ?? 'float16_b64';
    if (dtype != 'float16_b64') {
      throw FormatException('Unsupported tensor dtype: $dtype');
    }
    var expectedCount = 1;
    for (final d in shape) {
      if (d <= 0) {
        throw FormatException('Invalid tensor dimension $d in shape $shape');
      }
      expectedCount *= d;
    }
    final bytes = base64Decode(json['data'] as String);
    final count = bytes.lengthInBytes ~/ 2;
    if (count != expectedCount) {
      throw FormatException(
        'Tensor element count mismatch: expected $expectedCount for shape $shape, got $count',
      );
    }
    final bd = ByteData.sublistView(bytes);
    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      out[i] = decodeFloat16(bd.getUint16(i * 2, Endian.little));
    }
    return _PackedTensor(shape: shape, data: out);
  }
}

/// Detailed outputs returned for cross-language Python parity verification.
@immutable
class ContinuousNeuralDebugResult {
  const ContinuousNeuralDebugResult({
    required this.english,
    required this.decodedTokens,
    required this.seqConfidence,
    required this.ctcTokens,
    required this.ctcConfidence,
    required this.encMeanHead,
    required this.firstStepLogitsHead,
    this.encMeanFull,
  });

  final String english;
  final List<String> decodedTokens;
  final double seqConfidence;
  final List<String> ctcTokens;
  final double ctcConfidence;
  final List<double> encMeanHead;
  final List<double> firstStepLogitsHead;
  final List<double>? encMeanFull;
}

class _BeamHypothesis {
  const _BeamHypothesis({
    required this.scoreSum,
    required this.seqIds,
    required this.state,
    required this.done,
  });

  final double scoreSum;
  final List<int> seqIds;
  final Float32List state;
  final bool done;

  double get rankScore => scoreSum / math.pow(seqIds.length, 0.7);
}

/// On-device pure-Dart neural translator executing `ContinuousIslNet`
/// (`Conv1d + LayerNorm + GELU -> BiGRU -> CTC + Bahdanau Attention GRU Seq2Seq`)
/// stored in IEEE-754 float16 base64 JSON (`isl-continuous-translator-v1.json`).
class ContinuousNeuralTranslatorBackend implements ContinuousTranslationBackend {
  ContinuousNeuralTranslatorBackend._({
    required this.modelVersion,
    required this.supportedDomains,
    required this.featureTransform,
    required this.rawInputDim,
    required this.inputDim,
    required this.maxFrames,
    required this.maxDecodeLen,
    required this.beamWidth,
    required this.convDim,
    required this.gruHidden,
    required this.encDim,
    required this.attnDim,
    required this.embDim,
    required this.decDim,
    required this.mean,
    required this.std,
    required this.clip,
    required this.ctcVocab,
    required this.enVocab,
    required this.bosId,
    required this.eosId,
    required this.conv1W,
    required this.conv1B,
    required this.norm1W,
    required this.norm1B,
    required this.conv2W,
    required this.conv2B,
    required this.norm2W,
    required this.norm2B,
    required this.gruFwdIhW,
    required this.gruFwdHhW,
    required this.gruFwdIhB,
    required this.gruFwdHhB,
    required this.gruBwdIhW,
    required this.gruBwdHhW,
    required this.gruBwdIhB,
    required this.gruBwdHhB,
    required this.encNormW,
    required this.encNormB,
    required this.ctcW,
    required this.ctcB,
    required this.tokEmbW,
    required this.decInitW,
    required this.decInitB,
    required this.encKeyW,
    required this.encKeyB,
    required this.decQueryW,
    required this.decQueryB,
    required this.attnV,
    required this.decGruIhW,
    required this.decGruHhW,
    required this.decGruIhB,
    required this.decGruHhB,
    required this.outProjW,
    required this.outProjB,
    required this.outVocabW,
    required this.outVocabB,
  });

  static const String supportedFormatVersion = 'isl-continuous-seq2seq-ctc-v1';
  static const String featureTransformCanonicalV2 = 'isl-canonical-v2';
  static const int canonicalFeatureDim = 142;
  static const List<int> _fingertipNonWristIndices = [3, 7, 11, 15, 19];

  @override
  final String modelVersion;
  @override
  final List<String> supportedDomains;

  final String featureTransform;
  final int rawInputDim;
  final int inputDim;
  final int maxFrames;
  final int maxDecodeLen;
  final int beamWidth;
  final int convDim;
  final int gruHidden;
  final int encDim;
  final int attnDim;
  final int embDim;
  final int decDim;
  final Float32List mean;
  final Float32List std;
  final double clip;
  final List<String> ctcVocab;
  final List<String> enVocab;
  final int bosId;
  final int eosId;

  final Float32List conv1W;
  final Float32List conv1B;
  final Float32List norm1W;
  final Float32List norm1B;
  final Float32List conv2W;
  final Float32List conv2B;
  final Float32List norm2W;
  final Float32List norm2B;

  final Float32List gruFwdIhW;
  final Float32List gruFwdHhW;
  final Float32List gruFwdIhB;
  final Float32List gruFwdHhB;
  final Float32List gruBwdIhW;
  final Float32List gruBwdHhW;
  final Float32List gruBwdIhB;
  final Float32List gruBwdHhB;
  final Float32List? encNormW;
  final Float32List? encNormB;

  final Float32List ctcW;
  final Float32List ctcB;

  final Float32List tokEmbW;
  final Float32List decInitW;
  final Float32List decInitB;
  final Float32List encKeyW;
  final Float32List encKeyB;
  final Float32List decQueryW;
  final Float32List decQueryB;
  final Float32List attnV;
  final Float32List decGruIhW;
  final Float32List decGruHhW;
  final Float32List decGruIhB;
  final Float32List decGruHhB;
  final Float32List outProjW;
  final Float32List outProjB;
  final Float32List outVocabW;
  final Float32List outVocabB;

  factory ContinuousNeuralTranslatorBackend.fromManifest(
    Map<String, dynamic> json,
  ) {
    if (json['format_version'] != supportedFormatVersion) {
      throw FormatException(
        'Expected $supportedFormatVersion, got ${json['format_version']}',
      );
    }
    final dims = json['dims'] as Map<String, dynamic>;
    final norm = json['normalization'] as Map<String, dynamic>;
    final weights = json['weights'] as Map<String, dynamic>;

    final inputDim = (json['input_dim'] as num).toInt();
    final rawInputDim = (json['raw_input_dim'] as num?)?.toInt() ?? 115;
    final convDim = (dims['conv_dim'] as num).toInt();
    final gruHidden = (dims['gru_hidden'] as num).toInt();
    final encDim = (dims['enc_dim'] as num).toInt();
    final attnDim = (dims['attn_dim'] as num).toInt();
    final embDim = (dims['emb_dim'] as num).toInt();
    final decDim = (dims['dec_dim'] as num).toInt();
    if (encDim != gruHidden * 2) {
      throw FormatException('Expected enc_dim=${gruHidden * 2}, got $encDim');
    }

    final ctcVocab = (json['ctc_vocab'] as List<dynamic>)
        .map((e) => e.toString())
        .toList(growable: false);
    final enVocab = (json['en_vocab'] as List<dynamic>)
        .map((e) => e.toString())
        .toList(growable: false);
    final bosId = enVocab.indexOf('<bos>');
    final eosId = enVocab.indexOf('<eos>');
    if (bosId < 0 || eosId < 0) {
      throw const FormatException('en_vocab missing <bos> or <eos>');
    }

    final meanList = Float32List.fromList(
      (norm['mean'] as List<dynamic>).map((v) => (v as num).toDouble()).toList(),
    );
    final stdList = Float32List.fromList(
      (norm['std'] as List<dynamic>).map((v) => (v as num).toDouble()).toList(),
    );
    if (meanList.length != inputDim || stdList.length != inputDim) {
      throw FormatException(
        'Normalization length mismatch: expected $inputDim, got mean=${meanList.length}, std=${stdList.length}',
      );
    }
    for (var i = 0; i < inputDim; i++) {
      if (!meanList[i].isFinite || !stdList[i].isFinite || stdList[i] <= 0.0) {
        throw FormatException('Invalid normalization stats at index $i');
      }
    }

    Float32List reqTensor(String name, List<int> expectedShape) {
      final raw = weights[name];
      if (raw is! Map<String, dynamic>) {
        throw FormatException('Missing weight tensor: $name');
      }
      final packed = _PackedTensor.fromJson(raw);
      if (!listEquals(packed.shape, expectedShape)) {
        throw FormatException(
          'Shape mismatch for $name: expected $expectedShape, got ${packed.shape}',
        );
      }
      return packed.data;
    }

    Float32List? optTensor(String name, List<int> expectedShape) {
      final raw = weights[name];
      if (raw == null) return null;
      if (raw is! Map<String, dynamic>) {
        throw FormatException('Invalid optional weight tensor: $name');
      }
      final packed = _PackedTensor.fromJson(raw);
      if (!listEquals(packed.shape, expectedShape)) {
        throw FormatException(
          'Shape mismatch for $name: expected $expectedShape, got ${packed.shape}',
        );
      }
      return packed.data;
    }

    return ContinuousNeuralTranslatorBackend._(
      modelVersion: json['model_version'] as String? ?? 'isl-continuous-translator-v1',
      supportedDomains: ((json['supported_domains'] as List<dynamic>?) ?? const ['everyday'])
          .map((e) => e.toString())
          .toList(growable: false),
      featureTransform: json['feature_transform'] as String? ?? 'raw-115',
      rawInputDim: rawInputDim,
      inputDim: inputDim,
      maxFrames: (json['max_frames'] as num?)?.toInt() ?? 64,
      maxDecodeLen: (json['max_decode_len'] as num?)?.toInt() ?? 16,
      beamWidth: math.max(1, (json['beam_width'] as num?)?.toInt() ?? 1),
      convDim: convDim,
      gruHidden: gruHidden,
      encDim: encDim,
      attnDim: attnDim,
      embDim: embDim,
      decDim: decDim,
      mean: meanList,
      std: stdList,
      clip: (norm['clip'] as num?)?.toDouble() ?? 6.0,
      ctcVocab: ctcVocab,
      enVocab: enVocab,
      bosId: bosId,
      eosId: eosId,
      conv1W: reqTensor('conv1.weight', [convDim, inputDim, 5]),
      conv1B: reqTensor('conv1.bias', [convDim]),
      norm1W: reqTensor('norm1.weight', [convDim]),
      norm1B: reqTensor('norm1.bias', [convDim]),
      conv2W: reqTensor('conv2.weight', [convDim, convDim, 3]),
      conv2B: reqTensor('conv2.bias', [convDim]),
      norm2W: reqTensor('norm2.weight', [convDim]),
      norm2B: reqTensor('norm2.bias', [convDim]),
      gruFwdIhW: reqTensor('bigru.weight_ih_l0', [3 * gruHidden, convDim]),
      gruFwdHhW: reqTensor('bigru.weight_hh_l0', [3 * gruHidden, gruHidden]),
      gruFwdIhB: reqTensor('bigru.bias_ih_l0', [3 * gruHidden]),
      gruFwdHhB: reqTensor('bigru.bias_hh_l0', [3 * gruHidden]),
      gruBwdIhW: reqTensor('bigru.weight_ih_l0_reverse', [3 * gruHidden, convDim]),
      gruBwdHhW: reqTensor('bigru.weight_hh_l0_reverse', [3 * gruHidden, gruHidden]),
      gruBwdIhB: reqTensor('bigru.bias_ih_l0_reverse', [3 * gruHidden]),
      gruBwdHhB: reqTensor('bigru.bias_hh_l0_reverse', [3 * gruHidden]),
      encNormW: optTensor('enc_norm.weight', [encDim]),
      encNormB: optTensor('enc_norm.bias', [encDim]),
      ctcW: reqTensor('ctc_head.weight', [ctcVocab.length, encDim]),
      ctcB: reqTensor('ctc_head.bias', [ctcVocab.length]),
      tokEmbW: reqTensor('tok_emb.weight', [enVocab.length, embDim]),
      decInitW: reqTensor('dec_init.weight', [decDim, encDim]),
      decInitB: reqTensor('dec_init.bias', [decDim]),
      encKeyW: reqTensor('enc_key.weight', [attnDim, encDim]),
      encKeyB: reqTensor('enc_key.bias', [attnDim]),
      decQueryW: reqTensor('dec_query.weight', [attnDim, decDim]),
      decQueryB: reqTensor('dec_query.bias', [attnDim]),
      attnV: reqTensor('attn_v', [attnDim]),
      decGruIhW: reqTensor('dec_gru.weight_ih', [3 * decDim, embDim + encDim]),
      decGruHhW: reqTensor('dec_gru.weight_hh', [3 * decDim, decDim]),
      decGruIhB: reqTensor('dec_gru.bias_ih', [3 * decDim]),
      decGruHhB: reqTensor('dec_gru.bias_hh', [3 * decDim]),
      outProjW: reqTensor('out_proj.weight', [decDim, decDim + encDim + embDim]),
      outProjB: reqTensor('out_proj.bias', [decDim]),
      outVocabW: reqTensor('out_vocab.weight', [enVocab.length, decDim]),
      outVocabB: reqTensor('out_vocab.bias', [enVocab.length]),
    );
  }

  static double _tanh(double x) {
    if (x > 20.0) return 1.0;
    if (x < -20.0) return -1.0;
    final e2x = math.exp(2.0 * x);
    return (e2x - 1.0) / (e2x + 1.0);
  }

  static double _sigmoid(double x) {
    final c = x.clamp(-40.0, 40.0);
    return 1.0 / (1.0 + math.exp(-c));
  }

  static final double _geluSqrt2OverPi = math.sqrt(2.0 / math.pi);

  static double _geluTanh(double x) =>
      0.5 * x * (1.0 + _tanh(_geluSqrt2OverPi * (x + 0.044715 * x * x * x)));

  static void _softmaxInPlace(Float32List x, int offset, int length) {
    var m = x[offset];
    for (var i = 1; i < length; i++) {
      final v = x[offset + i];
      if (v > m) m = v;
    }
    var sum = 0.0;
    for (var i = 0; i < length; i++) {
      final e = math.exp(x[offset + i] - m);
      x[offset + i] = e;
      sum += e;
    }
    final inv = sum > 0.0 ? 1.0 / sum : 1.0;
    for (var i = 0; i < length; i++) {
      x[offset + i] *= inv;
    }
  }

  static List<double> _logSoftmax(Float32List logits) {
    final n = logits.length;
    var m = logits[0];
    for (var i = 1; i < n; i++) {
      if (logits[i] > m) m = logits[i];
    }
    var sumExp = 0.0;
    for (var i = 0; i < n; i++) {
      sumExp += math.exp(logits[i] - m);
    }
    final logZ = m + math.log(sumExp > 0.0 ? sumExp : 1.0);
    return [for (var i = 0; i < n; i++) logits[i] - logZ];
  }

  static double _hypot(double dx, double dy) => math.sqrt(dx * dx + dy * dy);

  static double _exactMedian(List<double> values, double fallback) {
    if (values.isEmpty) return fallback;
    final sorted = List<double>.of(values)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return 0.5 * (sorted[mid - 1] + sorted[mid]);
  }

  /// Extracts 142-dim camera/scale-invariant + temporal velocity features
  /// matching Python `extract_canonical_features_v2`.
  static Float32List extractCanonicalFeaturesV2(List<List<double>> rawFrames) {
    final tLen = rawFrames.length;
    final out = Float32List(tLen * canonicalFeatureDim);
    if (tLen == 0) return out;

    final lPres = List<bool>.filled(tLen, false);
    final rPres = List<bool>.filled(tLen, false);
    final pValid = List<bool>.filled(tLen, false);
    final lScale = Float32List(tLen);
    final rScale = Float32List(tLen);
    final activeWx = <double>[];
    final activeWy = <double>[];
    final activeScales = <double>[];

    double at(List<double> f, int idx) => idx < f.length ? f[idx] : 0.0;

    for (var t = 0; t < tLen; t++) {
      final f = rawFrames[t];
      final off = t * canonicalFeatureDim;
      final lp = at(f, 84) > 0.5;
      final rp = at(f, 85) > 0.5;
      lPres[t] = lp;
      rPres[t] = rp;
      pValid[t] = at(f, 111) > 0.5;

      if (lp) {
        final wx = at(f, 0);
        final wy = at(f, 1);
        var lRad = 0.0;
        for (var j = 1; j <= 20; j++) {
          final d = _hypot(at(f, j * 2) - wx, at(f, j * 2 + 1) - wy);
          if (d > lRad) lRad = d;
        }
        final sc = math.max(at(f, 89), math.max(0.45 * lRad, 0.025));
        lScale[t] = sc;
        activeWx.add(wx);
        activeWy.add(wy);
        activeScales.add(sc);
        for (var j = 1; j <= 20; j++) {
          final dst = off + (j - 1) * 2;
          out[dst] = (at(f, j * 2) - wx) / sc;
          out[dst + 1] = (at(f, j * 2 + 1) - wy) / sc;
        }
      }

      if (rp) {
        final wx = at(f, 42);
        final wy = at(f, 43);
        var rRad = 0.0;
        for (var j = 1; j <= 20; j++) {
          final d = _hypot(at(f, 42 + j * 2) - wx, at(f, 42 + j * 2 + 1) - wy);
          if (d > rRad) rRad = d;
        }
        final sc = math.max(at(f, 90), math.max(0.45 * rRad, 0.025));
        rScale[t] = sc;
        activeWx.add(wx);
        activeWy.add(wy);
        activeScales.add(sc);
        for (var j = 1; j <= 20; j++) {
          final dst = off + 40 + (j - 1) * 2;
          out[dst] = (at(f, 42 + j * 2) - wx) / sc;
          out[dst + 1] = (at(f, 42 + j * 2 + 1) - wy) / sc;
        }
      }
    }

    var cx = 0.5;
    var cy = 0.5;
    var uttSc = 0.1;
    if (activeWx.isNotEmpty) {
      var sumX = 0.0;
      var sumY = 0.0;
      for (var i = 0; i < activeWx.length; i++) {
        sumX += activeWx[i];
        sumY += activeWy[i];
      }
      cx = sumX / activeWx.length;
      cy = sumY / activeWy.length;
      uttSc = math.max(_exactMedian(activeScales, 0.1), 0.03);
    }

    for (var t = 0; t < tLen; t++) {
      final f = rawFrames[t];
      final off = t * canonicalFeatureDim;
      final prevOff = (t - 1) * canonicalFeatureDim;
      final lp = lPres[t];
      final rp = rPres[t];
      final both = lp && rp;

      if (lp) {
        out[off + 80] = (at(f, 0) - cx) / uttSc;
        out[off + 81] = (at(f, 1) - cy) / uttSc;
        out[off + 114] = math.log(lScale[t] / uttSc);
        out[off + 116] = at(f, 91) / lScale[t];
      }
      if (rp) {
        out[off + 82] = (at(f, 42) - cx) / uttSc;
        out[off + 83] = (at(f, 43) - cy) / uttSc;
        out[off + 115] = math.log(rScale[t] / uttSc);
        out[off + 117] = at(f, 92) / rScale[t];
      }
      if (both) {
        final dx = (at(f, 42) - at(f, 0)) / uttSc;
        final dy = (at(f, 43) - at(f, 1)) / uttSc;
        out[off + 84] = dx;
        out[off + 85] = dy;
        out[off + 86] = _hypot(dx, dy);
      }

      if (t > 0) {
        if (lp && lPres[t - 1]) {
          out[off + 87] = out[off + 80] - out[prevOff + 80];
          out[off + 88] = out[off + 81] - out[prevOff + 81];
          for (var k = 0; k < _fingertipNonWristIndices.length; k++) {
            final src = _fingertipNonWristIndices[k] * 2;
            final dst = 94 + k * 2;
            out[off + dst] = out[off + src] - out[prevOff + src];
            out[off + dst + 1] = out[off + src + 1] - out[prevOff + src + 1];
          }
        }
        if (rp && rPres[t - 1]) {
          out[off + 89] = out[off + 82] - out[prevOff + 82];
          out[off + 90] = out[off + 83] - out[prevOff + 83];
          for (var k = 0; k < _fingertipNonWristIndices.length; k++) {
            final src = 40 + _fingertipNonWristIndices[k] * 2;
            final dst = 104 + k * 2;
            out[off + dst] = out[off + src] - out[prevOff + src];
            out[off + dst + 1] = out[off + src + 1] - out[prevOff + src + 1];
          }
        }
        if (both && lPres[t - 1] && rPres[t - 1]) {
          out[off + 91] = out[off + 84] - out[prevOff + 84];
          out[off + 92] = out[off + 85] - out[prevOff + 85];
          out[off + 93] = out[off + 86] - out[prevOff + 86];
        }
      }

      out[off + 118] = at(f, 84);
      out[off + 119] = at(f, 85);
      for (var i = 0; i < 19; i++) {
        out[off + 120 + i] = at(f, 93 + i);
      }
      if (pValid[t] && lp) {
        out[off + 139] = at(f, 112) / uttSc;
      }
      if (pValid[t] && rp) {
        out[off + 140] = at(f, 113) / uttSc;
      }
      out[off + 141] = at(f, 114) / uttSc;
    }

    return out;
  }

  static List<List<double>> _trimInactiveEdges(List<List<double>> frames) {
    var first = -1;
    var last = -1;
    for (var t = 0; t < frames.length; t++) {
      final f = frames[t];
      var active = (f.length > 84 && f[84] > 0.5) || (f.length > 85 && f[85] > 0.5);
      if (!active) {
        final scanEnd = math.min(93, f.length);
        for (var i = 0; i < scanEnd; i++) {
          if (f[i].abs() > 1e-6) {
            active = true;
            break;
          }
        }
      }
      if (active) {
        if (first < 0) first = t;
        last = t;
      }
    }
    if (first < 0 || last < first) return const [];
    return frames.sublist(first, last + 1);
  }

  List<List<double>> _resample(List<List<double>> frames) {
    final n = frames.length;
    if (n <= maxFrames || n == 0) return frames;
    if (maxFrames <= 1) return [frames.first];
    return [
      for (var i = 0; i < maxFrames; i++)
        frames[(i * (n - 1)) ~/ (maxFrames - 1)],
    ];
  }

  Float32List _conv1d(
    Float32List x,
    int tIn,
    int cIn,
    Float32List w,
    Float32List b,
    int cOut,
    int kernel, {
    required int stride,
    required int padding,
  }) {
    final tOut = (tIn + 2 * padding - kernel) ~/ stride + 1;
    final out = Float32List(tOut * cOut);
    final strideW = cIn * kernel;
    for (var t = 0; t < tOut; t++) {
      final baseT = t * stride - padding;
      final outOff = t * cOut;
      for (var oc = 0; oc < cOut; oc++) {
        var acc = b[oc];
        final wOcOff = oc * strideW;
        for (var ic = 0; ic < cIn; ic++) {
          final wIcOff = wOcOff + ic * kernel;
          for (var k = 0; k < kernel; k++) {
            final srcT = baseT + k;
            if (srcT >= 0 && srcT < tIn) {
              acc += x[srcT * cIn + ic] * w[wIcOff + k];
            }
          }
        }
        out[outOff + oc] = acc;
      }
    }
    return out;
  }

  void _layerNormInPlace(
    Float32List x,
    int tLen,
    int channels,
    Float32List gamma,
    Float32List beta, {
    bool applyGelu = false,
  }) {
    for (var t = 0; t < tLen; t++) {
      final off = t * channels;
      var meanVal = 0.0;
      for (var c = 0; c < channels; c++) {
        meanVal += x[off + c];
      }
      meanVal /= channels;
      var varVal = 0.0;
      for (var c = 0; c < channels; c++) {
        final d = x[off + c] - meanVal;
        varVal += d * d;
      }
      varVal /= channels;
      final invStd = 1.0 / math.sqrt(varVal + 1e-5);
      for (var c = 0; c < channels; c++) {
        final normVal = ((x[off + c] - meanVal) * invStd) * gamma[c] + beta[c];
        x[off + c] = applyGelu ? _geluTanh(normVal) : normVal;
      }
    }
  }

  Float32List _gruPass(
    Float32List x,
    int tLen,
    Float32List wIh,
    Float32List wHh,
    Float32List bIh,
    Float32List bHh, {
    required bool reverse,
  }) {
    final out = Float32List(tLen * gruHidden);
    final h = Float32List(gruHidden);
    final gi = Float32List(3 * gruHidden);
    final gh = Float32List(3 * gruHidden);

    for (var step = 0; step < tLen; step++) {
      final t = reverse ? (tLen - 1 - step) : step;
      final xOff = t * convDim;
      for (var g = 0; g < 3 * gruHidden; g++) {
        var accI = bIh[g];
        final wIOff = g * convDim;
        for (var j = 0; j < convDim; j++) {
          accI += wIh[wIOff + j] * x[xOff + j];
        }
        gi[g] = accI;

        var accH = bHh[g];
        final wHOff = g * gruHidden;
        for (var j = 0; j < gruHidden; j++) {
          accH += wHh[wHOff + j] * h[j];
        }
        gh[g] = accH;
      }

      final outOff = t * gruHidden;
      for (var k = 0; k < gruHidden; k++) {
        final r = _sigmoid(gi[k] + gh[k]);
        final z = _sigmoid(gi[gruHidden + k] + gh[gruHidden + k]);
        final n = _tanh(gi[2 * gruHidden + k] + r * gh[2 * gruHidden + k]);
        final nextH = (1.0 - z) * n + z * h[k];
        h[k] = nextH;
        out[outOff + k] = nextH;
      }
    }
    return out;
  }

  static String detokenizeEnglishTokens(List<String> tokens) {
    final out = <String>[];
    for (final raw in tokens) {
      final t = raw.trim();
      if (t.isEmpty ||
          t == '<pad>' ||
          t == '<bos>' ||
          t == '<eos>' ||
          t == '<unk>') {
        continue;
      }
      if ((t == '.' || t == ',' || t == '?' || t == '!') && out.isNotEmpty) {
        out[out.length - 1] = '${out.last}$t';
      } else {
        out.add(t);
      }
    }
    if (out.isEmpty) return '';
    var text = out.join(' ');
    text = '${text[0].toUpperCase()}${text.substring(1)}';
    text = text.replaceAll(RegExp(r'\bi\b'), 'I');
    return text;
  }

  ContinuousNeuralDebugResult forwardDetailedForTest(
    List<List<double>> rawFrames,
  ) {
    final sampled = _resample(rawFrames);
    final tLen = sampled.length;
    if (tLen == 0) {
      return const ContinuousNeuralDebugResult(
        english: '',
        decodedTokens: [],
        seqConfidence: 0.0,
        ctcTokens: [],
        ctcConfidence: 0.0,
        encMeanHead: [],
        firstStepLogitsHead: [],
      );
    }

    final x = Float32List(tLen * inputDim);
    if (featureTransform == featureTransformCanonicalV2) {
      final feat = extractCanonicalFeaturesV2(sampled);
      for (var t = 0; t < tLen; t++) {
        final off = t * inputDim;
        for (var i = 0; i < inputDim; i++) {
          x[off + i] = ((feat[off + i] - mean[i]) / std[i]).clamp(-clip, clip);
        }
      }
    } else {
      for (var t = 0; t < tLen; t++) {
        final src = sampled[t];
        final dstOff = t * inputDim;
        for (var i = 0; i < inputDim; i++) {
          final v = i < src.length ? src[i] : 0.0;
          x[dstOff + i] = ((v - mean[i]) / std[i]).clamp(-clip, clip);
        }
      }
    }

    var h = _conv1d(x, tLen, inputDim, conv1W, conv1B, convDim, 5, stride: 1, padding: 2);
    _layerNormInPlace(h, tLen, convDim, norm1W, norm1B, applyGelu: true);
    h = _conv1d(h, tLen, convDim, conv2W, conv2B, convDim, 3, stride: 2, padding: 1);
    final tEnc = (tLen + 1) ~/ 2;
    _layerNormInPlace(h, tEnc, convDim, norm2W, norm2B, applyGelu: true);

    final fwd = _gruPass(h, tEnc, gruFwdIhW, gruFwdHhW, gruFwdIhB, gruFwdHhB, reverse: false);
    final bwd = _gruPass(h, tEnc, gruBwdIhW, gruBwdHhW, gruBwdIhB, gruBwdHhB, reverse: true);

    final enc = Float32List(tEnc * encDim);
    for (var t = 0; t < tEnc; t++) {
      final eOff = t * encDim;
      final gOff = t * gruHidden;
      for (var k = 0; k < gruHidden; k++) {
        enc[eOff + k] = fwd[gOff + k];
        enc[eOff + gruHidden + k] = bwd[gOff + k];
      }
    }
    if (encNormW != null && encNormB != null) {
      _layerNormInPlace(enc, tEnc, encDim, encNormW!, encNormB!);
    }

    // Head 1: CTC decode
    final ctcV = ctcVocab.length;
    final ctcProbs = Float32List(ctcV);
    final ctcTokens = <String>[];
    final peakProbs = <double>[];
    var prevId = -1;
    for (var t = 0; t < tEnc; t++) {
      final eOff = t * encDim;
      for (var v = 0; v < ctcV; v++) {
        var acc = ctcB[v];
        final wOff = v * encDim;
        for (var k = 0; k < encDim; k++) {
          acc += ctcW[wOff + k] * enc[eOff + k];
        }
        ctcProbs[v] = acc;
      }
      _softmaxInPlace(ctcProbs, 0, ctcV);
      var bestId = 0;
      var bestP = ctcProbs[0];
      for (var v = 1; v < ctcV; v++) {
        if (ctcProbs[v] > bestP) {
          bestP = ctcProbs[v];
          bestId = v;
        }
      }
      if (bestId != 0 && bestId != prevId) {
        ctcTokens.add(ctcVocab[bestId]);
        peakProbs.add(bestP);
      } else if (bestId != 0 && bestId == prevId && peakProbs.isNotEmpty) {
        if (bestP > peakProbs.last) peakProbs[peakProbs.length - 1] = bestP;
      }
      prevId = bestId;
    }
    final ctcConf = peakProbs.isEmpty
        ? 0.0
        : peakProbs.reduce((a, b) => a + b) / peakProbs.length;

    // Head 2: Bahdanau Attention + GRU English Seq2Seq (Length-normalized Beam Search)
    final hMean = Float32List(encDim);
    for (var t = 0; t < tEnc; t++) {
      final eOff = t * encDim;
      for (var k = 0; k < encDim; k++) {
        hMean[k] += enc[eOff + k];
      }
    }
    for (var k = 0; k < encDim; k++) {
      hMean[k] /= tEnc;
    }

    final s0 = Float32List(decDim);
    for (var d = 0; d < decDim; d++) {
      var acc = decInitB[d];
      final wOff = d * encDim;
      for (var k = 0; k < encDim; k++) {
        acc += decInitW[wOff + k] * hMean[k];
      }
      s0[d] = _tanh(acc);
    }

    final keys = Float32List(tEnc * attnDim);
    for (var t = 0; t < tEnc; t++) {
      final eOff = t * encDim;
      final kOff = t * attnDim;
      for (var a = 0; a < attnDim; a++) {
        var acc = encKeyB[a];
        final wOff = a * encDim;
        for (var k = 0; k < encDim; k++) {
          acc += encKeyW[wOff + k] * enc[eOff + k];
        }
        keys[kOff + a] = acc;
      }
    }

    final enV = enVocab.length;
    final query = Float32List(attnDim);
    final energy = Float32List(tEnc);
    final ctx = Float32List(encDim);
    final decInDim = embDim + encDim;
    final decIn = Float32List(decInDim);
    final gi = Float32List(3 * decDim);
    final gh = Float32List(3 * decDim);
    final projInDim = decDim + encDim + embDim;
    final projIn = Float32List(projInDim);
    final outH = Float32List(decDim);
    var firstStepLogitsHead = const <double>[];

    (Float32List logits, Float32List nextS) decStep(int prevTok, Float32List s) {
      final embOff = prevTok * embDim;
      for (var a = 0; a < attnDim; a++) {
        var acc = decQueryB[a];
        final wOff = a * decDim;
        for (var d = 0; d < decDim; d++) {
          acc += decQueryW[wOff + d] * s[d];
        }
        query[a] = acc;
      }

      for (var t = 0; t < tEnc; t++) {
        final kOff = t * attnDim;
        var sum = 0.0;
        for (var a = 0; a < attnDim; a++) {
          sum += _tanh(keys[kOff + a] + query[a]) * attnV[a];
        }
        energy[t] = sum;
      }
      _softmaxInPlace(energy, 0, tEnc);

      for (var k = 0; k < encDim; k++) {
        var cAcc = 0.0;
        for (var t = 0; t < tEnc; t++) {
          cAcc += energy[t] * enc[t * encDim + k];
        }
        ctx[k] = cAcc;
      }

      for (var i = 0; i < embDim; i++) {
        decIn[i] = tokEmbW[embOff + i];
      }
      for (var i = 0; i < encDim; i++) {
        decIn[embDim + i] = ctx[i];
      }

      for (var g = 0; g < 3 * decDim; g++) {
        var accI = decGruIhB[g];
        final wIOff = g * decInDim;
        for (var j = 0; j < decInDim; j++) {
          accI += decGruIhW[wIOff + j] * decIn[j];
        }
        gi[g] = accI;

        var accH = decGruHhB[g];
        final wHOff = g * decDim;
        for (var j = 0; j < decDim; j++) {
          accH += decGruHhW[wHOff + j] * s[j];
        }
        gh[g] = accH;
      }

      final nextS = Float32List(decDim);
      for (var d = 0; d < decDim; d++) {
        final r = _sigmoid(gi[d] + gh[d]);
        final z = _sigmoid(gi[decDim + d] + gh[decDim + d]);
        final n = _tanh(gi[2 * decDim + d] + r * gh[2 * decDim + d]);
        nextS[d] = (1.0 - z) * n + z * s[d];
      }

      for (var d = 0; d < decDim; d++) {
        projIn[d] = nextS[d];
      }
      for (var k = 0; k < encDim; k++) {
        projIn[decDim + k] = ctx[k];
      }
      for (var i = 0; i < embDim; i++) {
        projIn[decDim + encDim + i] = tokEmbW[embOff + i];
      }

      for (var d = 0; d < decDim; d++) {
        var acc = outProjB[d];
        final wOff = d * projInDim;
        for (var j = 0; j < projInDim; j++) {
          acc += outProjW[wOff + j] * projIn[j];
        }
        outH[d] = _tanh(acc);
      }

      final stepLogits = Float32List(enV);
      for (var v = 0; v < enV; v++) {
        var acc = outVocabB[v];
        final wOff = v * decDim;
        for (var d = 0; d < decDim; d++) {
          acc += outVocabW[wOff + d] * outH[d];
        }
        stepLogits[v] = acc;
      }
      return (stepLogits, nextS);
    }

    var beams = <_BeamHypothesis>[
      _BeamHypothesis(
        scoreSum: 0.0,
        seqIds: [bosId],
        state: s0,
        done: false,
      ),
    ];

    for (var step = 0; step < maxDecodeLen; step++) {
      final candidates = <_BeamHypothesis>[];
      for (var beamIdx = 0; beamIdx < beams.length; beamIdx++) {
        final b = beams[beamIdx];
        if (b.done) {
          candidates.add(b);
          continue;
        }
        final (stepLogits, nextS) = decStep(b.seqIds.last, b.state);
        if (step == 0 && beamIdx == 0) {
          final count = math.min(12, enV);
          firstStepLogitsHead = [for (var i = 0; i < count; i++) stepLogits[i]];
        }
        final lp = _logSoftmax(stepLogits);
        final tokenIndices = List<int>.generate(enV, (i) => i);
        tokenIndices.sort((a, bIdx) {
          final cmp = lp[bIdx].compareTo(lp[a]);
          return cmp != 0 ? cmp : a.compareTo(bIdx);
        });
        final takeK = math.min(beamWidth, enV);
        for (var k = 0; k < takeK; k++) {
          final tid = tokenIndices[k];
          candidates.add(
            _BeamHypothesis(
              scoreSum: b.scoreSum + lp[tid],
              seqIds: [...b.seqIds, tid],
              state: nextS,
              done: tid == eosId,
            ),
          );
        }
      }
      candidates.sort((a, b) => b.rankScore.compareTo(a.rankScore));
      beams = candidates.take(beamWidth).toList(growable: false);
      if (beams.every((b) => b.done)) break;
    }

    final best = beams.first;
    final decodedTokens = <String>[
      for (final tid in best.seqIds.skip(1))
        if (tid != eosId) enVocab[tid],
    ];
    final seqConf = math.exp(best.scoreSum / math.max(1, decodedTokens.length + 1));
    final english = detokenizeEnglishTokens(decodedTokens);

    return ContinuousNeuralDebugResult(
      english: english,
      decodedTokens: decodedTokens,
      seqConfidence: seqConf,
      ctcTokens: ctcTokens,
      ctcConfidence: ctcConf,
      encMeanHead: [for (var i = 0; i < math.min(8, encDim); i++) hMean[i]],
      firstStepLogitsHead: firstStepLogitsHead,
      encMeanFull: hMean,
    );
  }

  @override
  ContinuousTranslationResult? translateSequence({
    required List<List<double>> sequenceFrames,
    required List<String> observedTokens,
    required bool isPartial,
    double threshold = 0.6,
  }) {
    final active = _trimInactiveEdges(sequenceFrames);
    if (active.length < 4) return null;

    // No-sign rejection. The 115-dim schema stores hand presence at indices
    // 84/85. With no hand evidence there is no linguistic input to translate,
    // so the seq2seq decoder must not emit a memorised sentence. This was the
    // mechanism behind the reported "Congratulations." output for empty input.
    var handEvidence = false;
    for (final frame in active) {
      if (frame.length > 85 && (frame[84] > 0.5 || frame[85] > 0.5)) {
        handEvidence = true;
        break;
      }
    }
    if (!handEvidence) {
      return ContinuousTranslationResult(
        englishText: isPartial
            ? TranslationSanityGuard.partialRecognitionMessage
            : TranslationSanityGuard.waitingForSigningMessage,
        signTokens: observedTokens,
        confidence: 0.0,
        isUncertain: true,
        isPartial: isPartial,
        modelVersion: modelVersion,
        uncertaintyReason: 'no_sign_detected',
      );
    }

    final out = forwardDetailedForTest(active);
    return selectDecodedResult(
      out: out,
      observedTokens: observedTokens,
      isPartial: isPartial,
      threshold: threshold,
      modelVersion: modelVersion,
    );
  }

  /// Gloss recognition and English translation are separate model outputs.
  /// A confident CTC sequence alone is never an English sentence.
  @visibleForTesting
  static ContinuousTranslationResult selectDecodedResult({
    required ContinuousNeuralDebugResult out,
    required List<String> observedTokens,
    required bool isPartial,
    required double threshold,
    required String modelVersion,
  }) {
    final mergedTokens = out.ctcTokens.isNotEmpty
        ? out.ctcTokens
        : observedTokens;

    if (out.english.isNotEmpty &&
        out.seqConfidence.isFinite &&
        out.seqConfidence >= threshold) {
      return ContinuousTranslationResult(
        englishText: out.english,
        signTokens: mergedTokens,
        confidence: out.seqConfidence,
        isUncertain: false,
        isPartial: isPartial,
        modelVersion: modelVersion,
        encMean: out.encMeanFull,
      );
    }

    final seqConf = out.seqConfidence.isFinite ? out.seqConfidence : 0.0;
    final ctcConf = out.ctcConfidence.isFinite ? out.ctcConfidence : 0.0;
    return ContinuousTranslationResult(
      englishText: isPartial
          ? TranslationSanityGuard.partialRecognitionMessage
          : TranslationSanityGuard.unsupportedSigningMessage,
      signTokens: mergedTokens,
      confidence: seqConf,
      isUncertain: true,
      isPartial: isPartial,
      modelVersion: modelVersion,
      uncertaintyReason: out.ctcTokens.isNotEmpty && ctcConf >= threshold
          ? 'gloss_only_no_translation'
          : 'below_confidence_threshold',
    );
  }
}
