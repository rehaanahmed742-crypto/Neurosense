import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/continuous_translation_service.dart';

void main() {
  test('confident glosses alone are never presented as an English translation', () {
    const output = ContinuousNeuralDebugResult(
      english: 'I need something.',
      decodedTokens: ['I', 'need', 'something'],
      seqConfidence: 0.2,
      ctcTokens: ['NOT', 'WATER'],
      ctcConfidence: 0.95,
      encMeanHead: [],
      firstStepLogitsHead: [],
    );
    final result = ContinuousNeuralTranslatorBackend.selectDecodedResult(
      out: output,
      observedTokens: const [],
      isPartial: false,
      threshold: 0.6,
      modelVersion: 'test',
    );
    expect(result.isUncertain, isTrue);
    expect(result.englishText, TranslationSanityGuard.unsupportedSigningMessage);
    expect(result.signTokens, ['NOT', 'WATER']);
    expect(result.uncertaintyReason, 'gloss_only_no_translation');
    expect(result.confidence, 0.2);
  });

  test('only an explicitly confirmed subtitle is speakable', () {
    for (final status in SubtitleStatus.values) {
      final subtitle = LiveSubtitleState(status: status, englishText: 'Test');
      expect(subtitle.isSpeakable, status == SubtitleStatus.confirmed);
    }
  });
}
