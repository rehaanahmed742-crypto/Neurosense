import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/open_vocab_isl_service.dart';

Map<String, dynamic> response({
  bool isSigning = true,
  bool accepted = true,
  double confidence = 0.91,
  String english = 'Where is the station?',
  String status = 'draft',
}) =>
    {
      'is_signing': isSigning,
      'glosses': ['STATION', 'WHERE'],
      'english': english,
      'confidence': confidence,
      'accepted': accepted,
      'status': status,
      'reason': 'accepted',
      'model': 'gemini-3.1-flash-lite',
      'prompt_version': 'isl-open-vocab-v1',
      'latency_ms': 120,
    };

void main() {
  group('OpenVocabTranslation', () {
    test('accepts a confident non-duplicate draft', () {
      final result = OpenVocabTranslation.fromJson(response());
      expect(result.canUpdateDraft(const ['Hello.']), isTrue);
    });

    test('rejects low confidence, non-signing and duplicates', () {
      expect(
          OpenVocabTranslation.fromJson(response(confidence: 0.42))
              .canUpdateDraft(const []),
          isFalse);
      expect(
          OpenVocabTranslation.fromJson(response(accepted: false))
              .canUpdateDraft(const []),
          isFalse);
      expect(
          OpenVocabTranslation.fromJson(response(isSigning: false))
              .canUpdateDraft(const []),
          isFalse);
      expect(
          OpenVocabTranslation.fromJson(response())
              .canUpdateDraft(const ['where is the station']),
          isFalse);
    });

    test('rejects malformed payloads', () {
      final bad = response();
      bad['unexpected'] = true;
      expect(
          () => OpenVocabTranslation.fromJson(bad),
          throwsA(isA<OpenVocabIslException>()));
      final outOfRange = response(confidence: 1.4);
      expect(
          () => OpenVocabTranslation.fromJson(outOfRange),
          throwsA(isA<OpenVocabIslException>()));
    });
  });

  group('OpenVocabIslService', () {
    test('sends ordered keyframes and continuity context', () async {
      String? capturedPath;
      Map<String, dynamic> capturedBody = {};
      final service = OpenVocabIslService(
        poster: (path, headers, body) async {
          capturedPath = path;
          capturedBody = jsonDecode(body) as Map<String, dynamic>;
          return jsonEncode(response());
        },
      );
      final result = await service.translate(
        frames: [Uint8List.fromList([1, 2, 3]), Uint8List.fromList([4, 5])],
        timestampsMs: [0, 200],
        previousEnglish: const ['Hello.', 'How are you?', 'Third ignored.'],
      );
      expect(capturedPath, OpenVocabIslService.translatePath);
      expect((capturedBody['frames'] as List).length, 2);
      expect(capturedBody['previous_english'], ['Hello.', 'How are you?']);
      expect(result.accepted, isTrue);
    });

    test('allows HTTP on a trusted private LAN but not on public hosts',
        () async {
      final lan = OpenVocabIslService(
        baseUrl: 'http://192.168.1.2:8001',
        poster: (_, __, ___) async => jsonEncode(response()),
      );
      await expectLater(
        lan.translate(
          frames: [Uint8List.fromList([1])],
          timestampsMs: const [0],
        ),
        completes,
      );
      final public = OpenVocabIslService(
        baseUrl: 'http://example.com',
        poster: (_, __, ___) async => jsonEncode(response()),
      );
      expect(
        public.translate(
          frames: [Uint8List.fromList([1])],
          timestampsMs: const [0],
        ),
        throwsA(
          isA<OpenVocabIslException>()
              .having((e) => e.code, 'code', 'secure_backend_required'),
        ),
      );
    });

    test('rejects inconsistent frame/timestamp lengths', () async {
      final service = OpenVocabIslService(
        poster: (_, __, ___) async => jsonEncode(response()),
      );
      expect(
        service.translate(
          frames: [Uint8List.fromList([1])],
          timestampsMs: const [0, 1],
        ),
        throwsA(isA<OpenVocabIslException>()),
      );
    });

    test('rejects out-of-order or repeated frame timestamps', () async {
      var requests = 0;
      final service = OpenVocabIslService(
        poster: (_, __, ___) async {
          requests++;
          return jsonEncode(response());
        },
      );
      for (final timestamps in [<int>[200, 100], <int>[100, 100]]) {
        await expectLater(
          service.translate(
            frames: [Uint8List.fromList([1]), Uint8List.fromList([2])],
            timestampsMs: timestamps,
          ),
          throwsA(isA<OpenVocabIslException>()),
        );
      }
      expect(requests, 0);
    });
  });
}
