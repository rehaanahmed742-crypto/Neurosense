import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/continuous_translation_service.dart';
import 'package:neurosense_x/features/gesturemind/data/local_video_keyframe_source.dart';
import 'package:neurosense_x/features/gesturemind/data/open_vocab_isl_service.dart';
import 'package:neurosense_x/features/gesturemind/data/recorded_video_translation_service.dart';

class FakeKeyframeSource implements LocalVideoKeyframeSource {
  @override
  Future<LocalVideoKeyframes> extract(
    String path, {
    double fps = 5,
    int maxDimension = 512,
  }) async {
    return LocalVideoKeyframes(
      timestampsMs: [0, 200, 400, 600, 800, 1000, 1200, 1400],
      jpegFrames: [
        for (var i = 0; i < 8; i++) Uint8List.fromList([i, i + 1, i + 2]),
      ],
    );
  }
}

Map<String, dynamic> response(String english) => {
      'is_signing': true,
      'glosses': ['WHERE', 'STATION'],
      'english': english,
      'confidence': 0.93,
      'accepted': true,
      'status': 'draft',
      'reason': 'accepted',
      'model': 'gemini-3.1-flash-lite',
      'prompt_version': 'isl-open-vocab-v1',
      'latency_ms': 100,
    };

void main() {
  test('online video processing refuses requests without session consent', () async {
    final temp = await Directory.systemTemp.createTemp('isl_video_consent_test');
    final file = File('${temp.path}/clip.mp4');
    await file.writeAsBytes([1]);
    addTearDown(() => temp.delete(recursive: true));
    var requests = 0;
    final service = RecordedVideoTranslationService(
      translationService: ContinuousIslTranslationService(),
      keyframeSource: FakeKeyframeSource(),
      openVocabService: OpenVocabIslService(
        poster: (_, __, ___) async {
          requests++;
          return jsonEncode(response('Where is the station?'));
        },
      ),
    );
    await expectLater(service.processVideo(file.path), throwsStateError);
    expect(requests, 0);
  });

  test('revoking video consent prevents later windows from being sent', () async {
    final temp = await Directory.systemTemp.createTemp('isl_video_revoke_test');
    final file = File('${temp.path}/clip.mp4');
    await file.writeAsBytes([1]);
    addTearDown(() => temp.delete(recursive: true));
    var consent = true;
    var requests = 0;
    final service = RecordedVideoTranslationService(
      translationService: ContinuousIslTranslationService(),
      keyframeSource: FakeKeyframeSource(),
      cloudConsent: () => consent,
      openVocabService: OpenVocabIslService(
        poster: (_, __, ___) async {
          requests++;
          consent = false;
          return jsonEncode(response('Where is the station?'));
        },
      ),
    );
    await expectLater(service.processVideo(file.path), throwsStateError);
    expect(requests, 1);
  });

  test('recorded video uses the same open-vocab pipeline and dedupes windows',
      () async {
    final temp = await Directory.systemTemp.createTemp('isl_video_test');
    final file = File('${temp.path}/clip.mp4');
    await file.writeAsBytes([1, 2, 3, 4]);
    addTearDown(() => temp.delete(recursive: true));

    var requests = 0;
    final service = RecordedVideoTranslationService(
      translationService: ContinuousIslTranslationService(),
      cloudConsent: () => true,
      keyframeSource: FakeKeyframeSource(),
      openVocabService: OpenVocabIslService(
        poster: (path, headers, body) async {
          requests++;
          final frames = (jsonDecode(body) as Map<String, dynamic>)['frames'] as List<dynamic>;
          expect((frames.first as Map<String, dynamic>)['mime'], 'image/jpeg');
          return jsonEncode(response('Where is the station?'));
        },
      ),
    );

    final result = await service.processVideo(file.path);
    expect(result.modelAvailable, isTrue);
    expect(result.segments, hasLength(1));
    expect(result.segments.first.englishText, 'Where is the station?');
    expect(result.segments.first.signTokens, ['WHERE', 'STATION']);
    expect(requests, greaterThan(1)); // overlapping windows were translated
  });
}
