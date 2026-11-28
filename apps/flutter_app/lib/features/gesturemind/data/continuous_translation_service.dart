import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'isl_inference_service.dart';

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
  bool get isSpeakable =>
      hasText &&
      (status == SubtitleStatus.finalized ||
          status == SubtitleStatus.userCorrected ||
          status == SubtitleStatus.confirmed);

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
  });

  final String englishText;
  final List<String> signTokens;
  final double confidence;
  final bool isUncertain;
  final bool isPartial;
  final String modelVersion;
  final String? uncertaintyReason;
}

/// Enforces Step 9 anti-hallucination and semantic-preservation guardrails on
/// any continuous translation output before displaying or speaking it.
abstract final class TranslationSanityGuard {
  static const String uncertainFallbackMessage =
      'Translation uncertain — please repeat or clarify.';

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
  };

  /// Validates [rawEnglish] against [sourceTokens] and [confidence].
  ///
  /// - Blocks empty/whitespace outputs and severe low-confidence guesses.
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
    if (cleaned.isEmpty) {
      return ContinuousTranslationResult(
        englishText: uncertainFallbackMessage,
        signTokens: sourceTokens,
        confidence: confidence,
        isUncertain: true,
        isPartial: isPartial,
        modelVersion: modelVersion,
        uncertaintyReason: 'empty_output',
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
      'assets/models/isl-continuous-translator-v1.json';

  final ContinuousTranslationBackend? _injectedBackend;
  final Future<String?> Function(String assetPath) _assetLoader;
  final String assetPath;

  ContinuousTranslationBackend? _backend;
  IslModelAvailability _availability = IslModelAvailability.unknown;
  String? _errorMessage;
  Future<IslModelAvailability>? _inFlightLoad;

  IslModelAvailability get availability => _availability;
  bool get isAvailable =>
      _availability == IslModelAvailability.available && _backend != null;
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
        _errorMessage = null;
        _availability = IslModelAvailability.unavailable;
        return _availability;
      }
      final parsed = jsonDecode(raw);
      if (parsed is! Map<String, dynamic>) {
        _backend = null;
        _errorMessage = 'Continuous ISL translator manifest must be a JSON object.';
        _availability = IslModelAvailability.error;
        return _availability;
      }
      // Future bundled TFLite/Seq2Seq manifests require verified weights.
      _backend = null;
      _errorMessage =
          'Continuous ISL translation weights are not yet bundled in this build.';
      _availability = IslModelAvailability.unavailable;
      return _availability;
    } catch (error) {
      _backend = null;
      _errorMessage = 'Failed to inspect continuous ISL model: $error';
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
    if (raw == null) return null;
    return TranslationSanityGuard.validate(
      rawEnglish: raw.englishText,
      sourceTokens: raw.signTokens,
      confidence: raw.confidence,
      threshold: threshold,
      isPartial: isPartial,
      modelVersion: raw.modelVersion,
    );
  }
}
