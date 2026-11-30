import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Open-vocabulary ISL translation result from the multimodal backend.
///
/// `accepted` is the server-side draft gate: the backend only sets it when
/// signing was visible, confidence >= 0.70 and the phrase is not a repeat.
class OpenVocabTranslation {
  const OpenVocabTranslation({
    required this.isSigning,
    required this.glosses,
    required this.english,
    required this.confidence,
    required this.accepted,
    required this.status,
    required this.reason,
    required this.model,
    required this.promptVersion,
    required this.latencyMs,
  });

  final bool isSigning;
  final List<String> glosses;
  final String english;
  final double confidence;
  final bool accepted;
  final String status;
  final String reason;
  final String model;
  final String promptVersion;
  final int latencyMs;

  static const minConfidence = 0.70;

  /// Client-side re-check: a malformed or low-confidence response never
  /// overwrites Live Draft, even if the backend gate is bypassed.
  bool canUpdateDraft(List<String> previousEnglish) {
    final text = english.trim();
    if (!accepted || !isSigning || text.isEmpty) return false;
    if (confidence < minConfidence) return false;
    final key = _normalise(text);
    return !previousEnglish.any((line) => _normalise(line) == key);
  }

  static String _normalise(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'''[.,?!'" ]+$'''), '');

  factory OpenVocabTranslation.fromJson(Map<String, dynamic> json) {
    const expectedKeys = {
      'is_signing',
      'glosses',
      'english',
      'confidence',
      'accepted',
      'status',
      'reason',
      'model',
      'prompt_version',
      'latency_ms',
    };
    if (!json.keys.every(expectedKeys.contains)) {
      throw const OpenVocabIslException('invalid_response');
    }
    final confidence = (json['confidence'] as num?)?.toDouble();
    if (confidence == null || confidence < 0 || confidence > 1) {
      throw const OpenVocabIslException('invalid_response');
    }
    return OpenVocabTranslation(
      isSigning: json['is_signing'] as bool? ?? false,
      glosses: (json['glosses'] as List<dynamic>? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      english: json['english'] as String? ?? '',
      confidence: confidence,
      accepted: json['accepted'] as bool? ?? false,
      status: json['status'] as String? ?? 'uncertain',
      reason: json['reason'] as String? ?? '',
      model: json['model'] as String? ?? 'unknown',
      promptVersion: json['prompt_version'] as String? ?? 'unknown',
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

class OpenVocabIslException implements Exception {
  const OpenVocabIslException(this.code);
  final String code;
  @override
  String toString() => 'OpenVocabIslException: $code';
}

typedef OpenVocabPoster = Future<String> Function(
  String path,
  Map<String, String> headers,
  String body,
);

/// Thin client for `POST /v1/isl/translate`. Inject [poster] in tests so no
/// paid provider request is ever made.
class OpenVocabIslService {
  OpenVocabIslService({
    this.baseUrl = 'http://127.0.0.1:8001',
    this.token = '',
    OpenVocabPoster? poster,
  }) : _poster = poster;

  static const translatePath = '/v1/isl/translate';
  static const availabilityPath = '/v1/isl/availability';

  final String baseUrl;
  final String token;
  final OpenVocabPoster? _poster;
  final Set<HttpClient> _clients = {};

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'X-User-Id': 'flutter-device',
        'X-Neurosense-Token': token,
      };

  Uri _endpoint(String path) {
    final base = Uri.tryParse(baseUrl);
    if (base == null ||
        !base.hasAuthority ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const OpenVocabIslException('invalid_backend_address');
    }
    final isLoopback = _isTrustedLocalHost(base.host);
    if (base.scheme != 'https' && !(base.scheme == 'http' && isLoopback)) {
      throw const OpenVocabIslException('secure_backend_required');
    }
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$prefix$path');
  }

  /// HTTP is allowed on loopback and RFC1918 private LAN addresses so a phone
  /// on the same trusted Wi-Fi can reach a local backend. Public HTTP is
  /// rejected; use HTTPS outside a trusted LAN.
  static bool _isTrustedLocalHost(String host) {
    if (host.toLowerCase() == 'localhost') return true;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback) return true;
    final bytes = ip.rawAddress;
    if (bytes.length != 4) return false;
    return bytes[0] == 10 ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31);
  }

  Future<String> _request(String path, String method, Object body) async {
    final uri = _endpoint(path); // validate even when a test poster is injected
    final poster = _poster;
    final encoded = jsonEncode(body);
    if (poster != null) return poster(path, _headers, encoded);
    final client = HttpClient();
    _clients.add(client);
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final request = method == 'GET'
          ? await client.getUrl(uri)
          : await client.postUrl(uri);
      request.followRedirects = false;
      _headers.forEach(request.headers.set);
      if (method != 'GET') {
        request.headers.contentType = ContentType.json;
        request.write(encoded);
      }
      final response = await request.close().timeout(const Duration(seconds: 25));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 25));
      if (response.statusCode >= 300) {
        throw OpenVocabIslException('http_${response.statusCode}');
      }
      return text;
    } on SocketException {
      throw const OpenVocabIslException('network_unavailable');
    } on TimeoutException {
      throw const OpenVocabIslException('timeout');
    } on HttpException {
      throw const OpenVocabIslException('network_unavailable');
    } on HandshakeException {
      throw const OpenVocabIslException('secure_connection_failed');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> availability() async {
    final text = await _request(availabilityPath, 'GET', const {});
    return Map<String, dynamic>.from(jsonDecode(text) as Map);
  }

  Future<OpenVocabTranslation> translate({
    required List<Uint8List> frames,
    required List<int> timestampsMs,
    List<String> previousEnglish = const [],
    String mimeType = 'image/png',
  }) async {
    if (frames.isEmpty || frames.length != timestampsMs.length) {
      throw const OpenVocabIslException('invalid_frame_sequence');
    }
    if (mimeType != 'image/png' && mimeType != 'image/jpeg') {
      throw const OpenVocabIslException('invalid_frame_mime');
    }
    for (var i = 0; i < timestampsMs.length; i++) {
      if (timestampsMs[i] < 0 || (i > 0 && timestampsMs[i] <= timestampsMs[i - 1])) {
        throw const OpenVocabIslException('invalid_frame_sequence');
      }
    }
    // The live camera supplies PNGs; local video supplies JPEG keyframes.
    if (frames.length > 6) {
      throw const OpenVocabIslException('too_many_frames');
    }
    final text = await _request(
      translatePath,
      'POST',
      {
        'frames': [
          for (var i = 0; i < frames.length; i++)
            {
              'data': base64Encode(frames[i]),
              'mime': mimeType,
              'timestamp_ms': timestampsMs[i],
            }
        ],
        'previous_english': previousEnglish.take(2).toList(),
      },
    );
    final parsed = Map<String, dynamic>.from(jsonDecode(text) as Map);
    return OpenVocabTranslation.fromJson(parsed);
  }

  void reset() {
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
  }
}
