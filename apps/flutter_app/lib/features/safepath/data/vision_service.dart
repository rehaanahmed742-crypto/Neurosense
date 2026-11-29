import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Scene description returned by the SafePath vision endpoint.
class SceneDescription {
  const SceneDescription({
    required this.description,
    required this.hazards,
    required this.isSafe,
  });

  final String description;
  final List<String> hazards;
  final bool isSafe;

  factory SceneDescription.fromJson(Map<String, dynamic> json) {
    return SceneDescription(
      description: json['description'] as String? ?? '',
      hazards: (json['hazards'] as List<dynamic>? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      isSafe: json['is_safe'] as bool? ?? false,
    );
  }
}

class SafePathVisionException implements Exception {
  const SafePathVisionException(this.code);
  final String code;
  @override
  String toString() => 'SafePathVisionException: $code';
}

/// Client for `/v1/vision/describe` and `/v1/vision/read`. The poster is
/// injectable so tests never call a paid provider.
class SafePathVisionService {
  SafePathVisionService({
    this.baseUrl = 'http://127.0.0.1:8001',
    this.token = '',
    VisionPoster? poster,
  }) : _poster = poster;

  static const describePath = '/v1/vision/describe';
  static const readPath = '/v1/vision/read';

  final String baseUrl;
  final String token;
  final VisionPoster? _poster;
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
      throw const SafePathVisionException('invalid_backend_address');
    }
    final address = InternetAddress.tryParse(base.host);
    final loopback =
        base.host.toLowerCase() == 'localhost' || (address?.isLoopback ?? false);
    if (base.scheme != 'https' && !(base.scheme == 'http' && loopback)) {
      throw const SafePathVisionException('secure_backend_required');
    }
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$prefix$path');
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
      final response = await request.close().timeout(const Duration(seconds: 30));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 30));
      if (response.statusCode >= 300) {
        throw SafePathVisionException('http_${response.statusCode}');
      }
      return text;
    } on SocketException {
      throw const SafePathVisionException('network_unavailable');
    } on TimeoutException {
      throw const SafePathVisionException('timeout');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<SceneDescription> describe(
    List<Uint8List> frames, {
    String hint = '',
  }) async {
    if (frames.isEmpty || frames.length > 4) {
      throw const SafePathVisionException('invalid_frame_count');
    }
    final text = await _post(describePath, {
      'frames': [
        for (final frame in frames)
          {
            'data': base64Encode(frame),
            'mime': 'image/jpeg',
          }
      ],
      'hint': hint,
    });
    return SceneDescription.fromJson(
      Map<String, dynamic>.from(jsonDecode(text) as Map),
    );
  }

  Future<String> read(Uint8List image) async {
    final text = await _post(readPath, {
      'image': {'data': base64Encode(image), 'mime': 'image/jpeg'},
    });
    final decoded = Map<String, dynamic>.from(jsonDecode(text) as Map);
    return decoded['text'] as String? ?? '';
  }

  void dispose() {
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
  }
}

typedef VisionPoster = Future<String> Function(
  String path,
  Map<String, String> headers,
  String body,
);
