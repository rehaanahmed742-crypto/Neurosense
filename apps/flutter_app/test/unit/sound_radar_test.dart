import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/biosense/domain/audio_events.dart';
import 'package:neurosense_x/features/biosense/domain/sound_radar.dart';

AudioClassificationResult _makeResult(
  List<AudioClassScore> predictions, {
  DateTime? timestamp,
  bool isUncertain = false,
}) {
  return AudioClassificationResult(
    modelVersion: 'yamnet-audioset-tflite',
    datasetSource: 'Google AudioSet YAMNet',
    reportedModelAccuracy: 0.0,
    reportedMacroF1: 0.0,
    predictions: predictions,
    topPrediction: predictions.isEmpty ? null : predictions.first,
    isMultiLabel: true,
    isUncertain: isUncertain,
    timestamp: timestamp ?? DateTime.utc(2026, 11, 27, 12, 0, 0),
  );
}

void main() {
  group('SoundRadarDetector', () {
    test('maps AudioSet labels case-insensitively and sorts high urgency ahead of medium', () {
      final now = DateTime.utc(2026, 11, 27, 12, 5, 0);
      final result = _makeResult([
        const AudioClassScore(label: 'Dog', confidence: 0.92),
        const AudioClassScore(label: 'Doorbell', confidence: 0.70),
        const AudioClassScore(label: 'sMoKe DeTeCtOr, sMoKe AlArM', confidence: 0.24),
        const AudioClassScore(label: 'Siren', confidence: 0.61),
        const AudioClassScore(label: 'Vehicle horn, car horn, honking', confidence: 0.30),
        const AudioClassScore(label: 'Shatter', confidence: 0.45),
        const AudioClassScore(label: 'Baby cry, infant cry', confidence: 0.55),
        const AudioClassScore(label: 'Telephone bell ringing', confidence: 0.40),
      ]);

      final alerts = SoundRadarDetector.evaluate(result, now: now);

      expect(alerts, hasLength(8));
      expect(alerts.sublist(0, 4).every((a) => a.urgency == 'high'), isTrue);
      expect(alerts.sublist(4).every((a) => a.urgency == 'medium'), isTrue);

      // Highest score high-urgency first, then remaining high-urgency down to smoke alarm (0.24).
      expect(
        alerts.sublist(0, 4).map((a) => a.category).toList(),
        equals([
          SoundRadarCategory.sirenEmergency,
          SoundRadarCategory.glassBreak,
          SoundRadarCategory.carHorn,
          SoundRadarCategory.smokeFireAlarm,
        ]),
      );

      // Medium-urgency alerts follow, even though Dog had score 0.92.
      expect(
        alerts.sublist(4).map((a) => a.category).toList(),
        equals([
          SoundRadarCategory.dogBark,
          SoundRadarCategory.doorbellKnock,
          SoundRadarCategory.babyCry,
          SoundRadarCategory.phoneRing,
        ]),
      );
      expect(alerts.every((a) => a.timestamp == now), isTrue);
    });

    test('applies alarmThreshold (0.22) for high urgency and standardThreshold (0.25) for medium urgency', () {
      final result = _makeResult([
        const AudioClassScore(label: 'Fire alarm', confidence: 0.23),
        const AudioClassScore(label: 'Knock', confidence: 0.24),
        const AudioClassScore(label: 'Ringtone', confidence: 0.25),
        const AudioClassScore(label: 'Car alarm', confidence: 0.21),
      ], isUncertain: true);

      final alerts = SoundRadarDetector.evaluate(result);

      expect(
        alerts.map((a) => a.category).toList(),
        equals([
          SoundRadarCategory.smokeFireAlarm,
          SoundRadarCategory.phoneRing,
        ]),
      );
    });

    test('deduplicates multiple labels in the same category keeping highest confidence', () {
      final result = _makeResult([
        const AudioClassScore(label: 'Police car (siren)', confidence: 0.35),
        const AudioClassScore(label: 'Ambulance (siren)', confidence: 0.78),
        const AudioClassScore(label: 'Ding-dong', confidence: 0.30),
        const AudioClassScore(label: 'Doorbell', confidence: 0.62),
        const AudioClassScore(label: 'Crying, sobbing', confidence: 0.44),
        const AudioClassScore(label: 'Bark', confidence: 0.52),
        const AudioClassScore(label: 'Glass', confidence: 0.29),
      ]);

      final alerts = SoundRadarDetector.evaluate(result);
      final byCategory = {for (final a in alerts) a.category: a};

      expect(byCategory[SoundRadarCategory.sirenEmergency]?.matchedLabel, 'Ambulance (siren)');
      expect(byCategory[SoundRadarCategory.sirenEmergency]?.score, 0.78);
      expect(byCategory[SoundRadarCategory.doorbellKnock]?.matchedLabel, 'Doorbell');
      expect(byCategory[SoundRadarCategory.babyCry]?.matchedLabel, 'Crying, sobbing');
      expect(byCategory[SoundRadarCategory.dogBark]?.matchedLabel, 'Bark');
      expect(byCategory[SoundRadarCategory.glassBreak]?.matchedLabel, 'Glass');
    });

    test('ignores unrelated labels and empty predictions', () {
      final emptyResult = _makeResult(const []);
      expect(SoundRadarDetector.evaluate(emptyResult), isEmpty);

      final speechOnly = _makeResult([
        const AudioClassScore(label: 'Speech', confidence: 0.95),
        const AudioClassScore(label: 'Music', confidence: 0.80),
      ]);
      expect(SoundRadarDetector.evaluate(speechOnly), isEmpty);
    });
  });

  group('SoundRadarCooldownFilter', () {
    test('suppresses duplicate rapid triggers within 4 seconds and allows after cooldown', () {
      final t0 = DateTime.utc(2026, 11, 27, 12, 0, 0);
      final filter = SoundRadarCooldownFilter();

      final siren = SoundRadarAlert(
        category: SoundRadarCategory.sirenEmergency,
        matchedLabel: 'Siren',
        score: 0.8,
        urgency: 'high',
        headline: 'Emergency siren detected',
        description: 'Siren nearby',
        timestamp: t0,
      );
      final doorbell = SoundRadarAlert(
        category: SoundRadarCategory.doorbellKnock,
        matchedLabel: 'Doorbell',
        score: 0.6,
        urgency: 'medium',
        headline: 'Doorbell or knocking',
        description: 'At door',
        timestamp: t0,
      );

      expect(filter.filter([siren], now: t0), hasLength(1));

      // Within 3.9 seconds: siren suppressed, independent doorbell allowed.
      final t1 = t0.add(const Duration(milliseconds: 3900));
      final second = filter.filter([siren, doorbell], now: t1);
      expect(second.map((a) => a.category).toList(), equals([SoundRadarCategory.doorbellKnock]));

      // Exactly at 4.0 seconds: siren allowed again, doorbell still in cooldown (only 100ms elapsed).
      final t2 = t0.add(const Duration(seconds: 4));
      final third = filter.filter([siren, doorbell], now: t2);
      expect(third.map((a) => a.category).toList(), equals([SoundRadarCategory.sirenEmergency]));

      filter.reset();
      expect(filter.filter([doorbell], now: t2), hasLength(1));
    });
  });
}
