import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/cloud_isl_service.dart';

Map<String, dynamic> _reply({
  required String sessionId,
  required int sequence,
  String status = 'translation_draft',
  String english = 'Need water.',
}) =>
    {
      'status': status,
      'english_translation': english,
      'recognized_signs': ['WATER'],
      'uncertain_segments': [],
      'needs_more_context': false,
      'clarification_message': '',
      'session_id': sessionId,
      'request_id': 'trusted-request-id',
      'sequence': sequence,
      'source_timestamps_ms': [100, 140],
      'model': 'gpt-6.2-astra',
      'prompt_version': 'isl-visual-interpretation-v1',
      'latency_ms': 12,
      'usage': {'input_tokens': 1200, 'output_tokens': 40},
    };

void main() {
  test('offline is the default engine and cloud never starts without consent', () async {
    expect(GestureIslEngine.offline, isNot(GestureIslEngine.openaiCloud));
    final service = CloudIslService(
      poster: (path, headers, body) async => throw StateError('must not be called'),
    );
    expect(
      () => service.translate(
        frames: [Uint8List.fromList([1, 2, 3])],
        timestampsMs: const [100],
        consent: false,
      ),
      throwsA(isA<CloudIslException>()),
    );
  });

  test('mocked cloud response is accepted only with trusted session metadata', () async {
    final calls = <String>[];
    final service = CloudIslService(
      poster: (path, headers, body) async {
        calls.add(path);
        if (path == CloudIslService.sessionsPath) {
          return jsonEncode({'session_id': 'session-1'});
        }
        return jsonEncode(_reply(sessionId: 'session-1', sequence: 0));
      },
    );
    final result = await service.translate(
      frames: [
        Uint8List.fromList([1, 2, 3]),
        Uint8List.fromList([4, 5, 6]),
      ],
      timestampsMs: const [100, 140],
      consent: true,
    );
    expect(calls, [CloudIslService.sessionsPath, CloudIslService.translatePath]);
    expect(result.englishTranslation, 'Need water.');
    expect(result.sessionId, 'session-1');
    expect(result.sequence, 0);
    expect(result.sourceTimestampsMs, [100, 140]);
    expect(service.sequence, 1);
  });

  test('stale response from another session is rejected', () async {
    final service = CloudIslService(
      poster: (path, headers, body) async {
        if (path == CloudIslService.sessionsPath) {
          return jsonEncode({'session_id': 'session-2'});
        }
        return jsonEncode(_reply(sessionId: 'another-session', sequence: 7));
      },
    );
    expect(
      () => service.translate(
        frames: [Uint8List.fromList([1])],
        timestampsMs: const [100],
        consent: true,
      ),
      throwsA(
        isA<CloudIslException>().having((e) => e.code, 'code', 'stale_response'),
      ),
    );
  });

  test('uncertain statuses never become confident translations', () async {
    final service = CloudIslService(
      poster: (path, headers, body) async {
        if (path == CloudIslService.sessionsPath) {
          return jsonEncode({'session_id': 's'});
        }
        return jsonEncode(
          _reply(sessionId: 's', sequence: 0, status: 'unsupported', english: ''),
        );
      },
    );
    final result = await service.translate(
      frames: [Uint8List.fromList([1])],
      timestampsMs: const [100],
      consent: true,
    );
    expect(result.isUncertain, isTrue);
    expect(result.englishTranslation, isEmpty);
  });
}
