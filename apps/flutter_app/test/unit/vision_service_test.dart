import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/safepath/data/vision_service.dart';

void main() {
  final frame = Uint8List.fromList([1, 2, 3, 4]);

  test('describe parses hazards and speaks the hint through the request', () async {
    String? capturedPath;
    Map<String, dynamic> body = {};
    final service = SafePathVisionService(
      poster: (path, headers, requestBody) async {
        capturedPath = path;
        body = jsonDecode(requestBody) as Map<String, dynamic>;
        return jsonEncode({
          'description': 'A staircase is ahead.',
          'hazards': ['stairs'],
          'is_safe': false,
        });
      },
    );
    final result = await service.describe([frame], hint: 'what is ahead');
    expect(capturedPath, SafePathVisionService.describePath);
    expect(body['hint'], 'what is ahead');
    expect(result.hazards, ['stairs']);
    expect(result.isSafe, isFalse);
  });

  test('read returns all visible text', () async {
    final service = SafePathVisionService(
      poster: (path, headers, body) async =>
          jsonEncode({'text': 'Chapter 1\nThe door opened.'}),
    );
    final text = await service.read(frame);
    expect(text, contains('Chapter 1'));
  });

  test('rejects an invalid frame count', () async {
    final service = SafePathVisionService(
      poster: (_, __, ___) async => throw StateError('must not be called'),
    );
    expect(service.describe(const []), throwsA(isA<SafePathVisionException>()));
  });
}
