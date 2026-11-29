import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// ISL translation engine selection.
///
/// [GestureIslEngine.openVocab] is the default: open-vocabulary multimodal
/// translation of arbitrary real-world ISL. [GestureIslEngine.offline] is the
/// explicit limited (~100 sentence) ISL-CSLTR fallback.
enum GestureIslEngine { openVocab, offline, openaiCloud, hybrid }

/// Trusted server-generated response fields. Model-generated identifiers are
/// never accepted as authoritative.
@immutable
class CloudIslInterpretation {
  const CloudIslInterpretation({
    required this.status,
    required this.englishTranslation,
    required this.recognizedSigns,
    required this.uncertainSegments,
    required this.needsMoreContext,
    required this.clarificationMessage,
    required this.sessionId,
    required this.requestId,
    required this.sequence,
    required this.sourceTimestampsMs,
    required this.model,
    required this.promptVersion,
    required this.latencyMs,
    required this.usage,
  });

  final String status;
  final String englishTranslation;
  final List<String> recognizedSigns;
  final List<String> uncertainSegments;
  final bool needsMoreContext;
  final String clarificationMessage;
  final String sessionId;
  final String requestId;
  final int sequence;
  final List<int> sourceTimestampsMs;
  final String model;
  final String promptVersion;
  final int latencyMs;
  final Map<String, dynamic> usage;

  bool get isUncertain => status != 'translation_draft';

  factory CloudIslInterpretation.fromJson(Map<String, dynamic> json) {
    List<String> strings(String key) =>
        (json[key] as List<dynamic>? ?? const [])
            .map((v) => v.toString())
            .toList(growable: false);
    return CloudIslInterpretation(
      status: json['status'] as String? ?? 'uncertain',
      englishTranslation: json['english_translation'] as String? ?? '',
      recognizedSigns: strings('recognized_signs'),
      uncertainSegments: strings('uncertain_segments'),
      needsMoreContext: json['needs_more_context'] as bool? ?? true,
      clarificationMessage: json['clarification_message'] as String? ?? '',
      sessionId: json['session_id'] as String? ?? '',
      requestId: json['request_id'] as String? ?? '',
      sequence: (json['sequence'] as num?)?.toInt() ?? -1,
      sourceTimestampsMs:
          (json['source_timestamps_ms'] as List<dynamic>? ?? const [])
              .map((v) => (v as num).toInt())
              .toList(growable: false),
      model: json['model'] as String? ?? 'unknown',
      promptVersion: json['prompt_version'] as String? ?? 'unknown',
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
      usage: json['usage'] is Map
          ? Map<String, dynamic>.from(json['usage'] as Map)
          : {},
    );
  }
}

class CloudIslException implements Exception {
  const CloudIslException(this.code);
  final String code;
  @override
  String toString() => 'CloudIslException: $code';
}

/// Injectable transport so unit tests never perform network calls.
typedef CloudPoster = Future<String> Function(
  String path,
  Map<String, String> headers,
  String body,
);

class CloudIslService {
  CloudIslService({
    this.baseUrl = 'http://127.0.0.1:8001',
    this.token = '',
    CloudPoster? poster,
  }) : _poster = poster;

  static const String availabilityPath = '/v1/cloud/availability';
  static const String sessionsPath = '/v1/cloud/sessions';
  static const String translatePath = '/v1/cloud/translate';

  final String baseUrl;
  final String token;
  final CloudPoster? _poster;
  String? _sessionId;
  int _sequence = 0;
  int _requestCount = 0;
  int _generation = 0;
  final Set<HttpClient> _clients = {};

  String? get sessionId => _sessionId;
  int get sequence => _sequence;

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
      throw const CloudIslException('invalid_backend_address');
    }
    final address = InternetAddress.tryParse(base.host);
    final isLoopback = base.host.toLowerCase() == 'localhost' ||
        (address?.isLoopback ?? false);
    if (base.scheme != 'https' && !(base.scheme == 'http' && isLoopback)) {
      throw const CloudIslException('secure_backend_required');
    }
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$prefix$path');
  }

  void _ensureCurrent(int generation) {
    if (generation != _generation) {
      throw const CloudIslException('cancelled');
    }
  }

  Future<String> _post(String path, Object body) async {
    final uri = _endpoint(path);
    final encoded = jsonEncode(body);
    final poster = _poster;
    if (poster != null) return poster(path, _headers, encoded);
    final client = HttpClient();
    _clients.add(client);
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.postUrl(uri);
      request.followRedirects = false;
      _headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.write(encoded);
      final response =
          await request.close().timeout(const Duration(seconds: 35));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 300) {
        throw CloudIslException('http_${response.statusCode}');
      }
      return text;
    } on SocketException {
      throw const CloudIslException('network_unavailable');
    } on TimeoutException {
      throw const CloudIslException('timeout');
    } on HttpException {
      throw const CloudIslException('network_unavailable');
    } on HandshakeException {
      throw const CloudIslException('secure_connection_failed');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> availability() async {
    final uri = _endpoint(availabilityPath);
    final poster = _poster;
    if (poster != null) {
      final text = await poster(availabilityPath, _headers, '{}');
      return Map<String, dynamic>.from(jsonDecode(text) as Map);
    }
    final client = HttpClient();
    _clients.add(client);
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      _headers.forEach(request.headers.set);
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 8));
      if (response.statusCode >= 300) {
        throw CloudIslException('http_${response.statusCode}');
      }
      return Map<String, dynamic>.from(jsonDecode(text) as Map);
    } on SocketException {
      throw const CloudIslException('network_unavailable');
    } on TimeoutException {
      throw const CloudIslException('timeout');
    } on HttpException {
      throw const CloudIslException('network_unavailable');
    } on HandshakeException {
      throw const CloudIslException('secure_connection_failed');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<void> startSession() async {
    final generation = _generation;
    final text = await _post(sessionsPath, const {});
    _ensureCurrent(generation);
    final parsed = Map<String, dynamic>.from(jsonDecode(text) as Map);
    _sessionId = parsed['session_id'] as String?;
    _sequence = 0;
    _requestCount = 0;
    if (_sessionId == null || _sessionId!.isEmpty) {
      throw const CloudIslException('invalid_session');
    }
  }

  Future<CloudIslInterpretation> translate({
    required List<Uint8List> frames,
    required List<int> timestampsMs,
    required bool consent,
    int maxRequests = 20,
  }) async {
    if (!consent) throw const CloudIslException('consent_required');
    final generation = _generation;
    if (_sessionId == null) await startSession();
    _ensureCurrent(generation);
    if (_requestCount >= maxRequests) {
      throw const CloudIslException('session_request_limit');
    }
    if (frames.isEmpty || frames.length != timestampsMs.length) {
      throw const CloudIslException('invalid_frame_sequence');
    }
    final expected = _sequence;
    final text = await _post(
      translatePath,
      {
        'session_id': _sessionId,
        'sequence': expected,
        'expected_sequence': expected,
        'consent': consent,
        'frames': [
          for (var i = 0; i < frames.length; i++)
            {
              'data': base64Encode(frames[i]),
              'mime': 'image/png',
              'timestamp_ms': timestampsMs[i],
            }
        ],
      },
    );
    _ensureCurrent(generation);
    final parsed = Map<String, dynamic>.from(jsonDecode(text) as Map);
    final result = CloudIslInterpretation.fromJson(parsed);
    if (result.sequence != expected || result.sessionId != _sessionId) {
      throw const CloudIslException('stale_response');
    }
    _sequence = expected + 1;
    _requestCount++;
    return result;
  }

  Future<void> cancel() async {
    final id = _sessionId;
    _generation++;
    _sessionId = null;
    _sequence = 0;
    _requestCount = 0;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    if (id == null) return;
    try {
      await _post('/v1/cloud/sessions/$id/cancel', const {});
    } on CloudIslException {
      // Cancellation is best-effort; local session state is always cleared.
    }
  }

  void reset() {
    _generation++;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    _sessionId = null;
    _sequence = 0;
    _requestCount = 0;
  }
}
