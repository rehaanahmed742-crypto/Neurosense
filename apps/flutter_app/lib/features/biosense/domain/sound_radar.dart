import 'audio_events.dart';

/// Safety and environmental alert categories surfaced by Deaf "Sound Radar".
enum SoundRadarCategory {
  smokeFireAlarm,
  sirenEmergency,
  glassBreak,
  carHorn,
  babyCry,
  doorbellKnock,
  phoneRing,
  dogBark,
}

/// High-contrast, haptic-ready alert derived from local audio classification.
class SoundRadarAlert {
  const SoundRadarAlert({
    required this.category,
    required this.matchedLabel,
    required this.score,
    required this.urgency,
    required this.headline,
    required this.description,
    required this.timestamp,
  });

  final SoundRadarCategory category;
  final String matchedLabel;
  final double score;

  /// `'high'` or `'medium'`
  final String urgency;
  final String headline;
  final String description;
  final DateTime timestamp;

  bool get isHighUrgency => urgency == 'high';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SoundRadarAlert &&
          runtimeType == other.runtimeType &&
          category == other.category &&
          matchedLabel == other.matchedLabel &&
          score == other.score &&
          urgency == other.urgency &&
          headline == other.headline &&
          description == other.description &&
          timestamp == other.timestamp;

  @override
  int get hashCode => Object.hash(
        category,
        matchedLabel,
        score,
        urgency,
        headline,
        description,
        timestamp,
      );
}

class _RadarRule {
  const _RadarRule({
    required this.category,
    required this.urgency,
    required this.headline,
    required this.description,
    required this.keywords,
  });

  final SoundRadarCategory category;
  final String urgency;
  final String headline;
  final String description;
  final List<String> keywords;
}

/// Maps AudioSet / YAMNet (and ESC-50) predictions into prioritized Deaf Sound
/// Radar alerts.
abstract final class SoundRadarDetector {
  static const List<_RadarRule> _rules = [
    _RadarRule(
      category: SoundRadarCategory.smokeFireAlarm,
      urgency: 'high',
      headline: 'Smoke or fire alarm detected',
      description:
          'Check your surroundings immediately and follow building evacuation routes if needed.',
      keywords: [
        'smoke detector',
        'smoke alarm',
        'fire alarm',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.sirenEmergency,
      urgency: 'high',
      headline: 'Emergency siren detected',
      description:
          'An ambulance, police, or fire siren may be nearby. Stay alert near roadways.',
      keywords: [
        'siren',
        'ambulance',
        'police car',
        'fire engine',
        'fire truck',
        'emergency vehicle',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.glassBreak,
      urgency: 'high',
      headline: 'Glass breaking sound detected',
      description:
          'A sharp shattering or glass impact sound was picked up nearby.',
      keywords: [
        'shatter',
        'glass',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.carHorn,
      urgency: 'high',
      headline: 'Vehicle horn or car alarm',
      description:
          'Traffic horn or vehicle alarm detected nearby. Check for approaching vehicles.',
      keywords: [
        'vehicle horn',
        'car horn',
        'honking',
        'car alarm',
        'air horn',
        'toot',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.babyCry,
      urgency: 'medium',
      headline: 'Baby or child crying',
      description:
          'Crying or sobbing sounds were detected nearby.',
      keywords: [
        'baby cry',
        'infant cry',
        'crying, sobbing',
        'crying',
        'sobbing',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.doorbellKnock,
      urgency: 'medium',
      headline: 'Doorbell or knocking',
      description:
          'Someone may be at the door.',
      keywords: [
        'doorbell',
        'ding-dong',
        'ding dong',
        'knock',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.phoneRing,
      urgency: 'medium',
      headline: 'Phone or bell ringing',
      description:
          'A telephone bell or ringtone was detected nearby.',
      keywords: [
        'telephone bell ringing',
        'ringtone',
        'telephone',
        'phone ring',
      ],
    ),
    _RadarRule(
      category: SoundRadarCategory.dogBark,
      urgency: 'medium',
      headline: 'Dog barking nearby',
      description:
          'A dog bark was detected in your surroundings.',
      keywords: [
        'bark',
        'dog',
        'howl',
        'yip',
      ],
    ),
  ];

  /// Evaluates [result] predictions into prioritized [SoundRadarAlert]s.
  ///
  /// High-urgency categories (`smokeFireAlarm`, `sirenEmergency`, `glassBreak`,
  /// `carHorn`) use [alarmThreshold] (default `0.22`); medium-urgency categories
  /// use [standardThreshold] (default `0.25`).
  static List<SoundRadarAlert> evaluate(
    AudioClassificationResult result, {
    DateTime? now,
    double alarmThreshold = 0.22,
    double standardThreshold = 0.25,
  }) {
    final effectiveTimestamp = now ?? result.timestamp;
    final candidates = <AudioClassScore>[
      ...result.predictions,
      if (result.topPrediction != null) result.topPrediction!,
    ];
    if (candidates.isEmpty) return const [];

    final bestByCategory = <SoundRadarCategory, SoundRadarAlert>{};

    for (final prediction in candidates) {
      if (!prediction.confidence.isFinite) continue;
      final normalizedLabel = prediction.label.trim().toLowerCase();
      if (normalizedLabel.isEmpty) continue;

      final rule = _matchRule(normalizedLabel);
      if (rule == null) continue;

      final score = prediction.confidence.clamp(0.0, 1.0);
      final threshold =
          rule.urgency == 'high' ? alarmThreshold : standardThreshold;
      if (score < threshold) continue;

      final existing = bestByCategory[rule.category];
      if (existing == null || score > existing.score) {
        bestByCategory[rule.category] = SoundRadarAlert(
          category: rule.category,
          matchedLabel: prediction.label.trim(),
          score: score,
          urgency: rule.urgency,
          headline: rule.headline,
          description: rule.description,
          timestamp: effectiveTimestamp,
        );
      }
    }

    if (bestByCategory.isEmpty) return const [];

    final alerts = bestByCategory.values.toList(growable: false);
    alerts.sort((a, b) {
      final urgencyRankA = a.isHighUrgency ? 0 : 1;
      final urgencyRankB = b.isHighUrgency ? 0 : 1;
      if (urgencyRankA != urgencyRankB) {
        return urgencyRankA.compareTo(urgencyRankB);
      }
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      return a.category.index.compareTo(b.category.index);
    });

    return List.unmodifiable(alerts);
  }

  static _RadarRule? _matchRule(String normalizedLabel) {
    for (final rule in _rules) {
      for (final keyword in rule.keywords) {
        if (normalizedLabel.contains(keyword)) {
          return rule;
        }
      }
    }
    return null;
  }
}

/// Suppresses duplicate rapid Sound Radar triggers per category within
/// [cooldown] (default 4 seconds).
class SoundRadarCooldownFilter {
  SoundRadarCooldownFilter({
    this.cooldown = const Duration(seconds: 4),
  });

  final Duration cooldown;
  final Map<SoundRadarCategory, DateTime> _lastTriggeredAt = {};

  /// Returns whether [category] is still within the suppression window at [now].
  bool isCoolingDown(SoundRadarCategory category, DateTime now) {
    final last = _lastTriggeredAt[category];
    if (last == null || now.isBefore(last)) return false;
    return now.difference(last) < cooldown;
  }

  /// Filters [alerts] against per-category cooldowns and records emitted ones.
  List<SoundRadarAlert> filter(
    List<SoundRadarAlert> alerts, {
    DateTime? now,
  }) {
    if (alerts.isEmpty) return const [];
    final emitted = <SoundRadarAlert>[];
    for (final alert in alerts) {
      final timestamp = now ?? alert.timestamp;
      if (isCoolingDown(alert.category, timestamp)) continue;
      _lastTriggeredAt[alert.category] = timestamp;
      emitted.add(alert);
    }
    return List.unmodifiable(emitted);
  }

  /// Clears all recorded trigger timestamps.
  void reset() => _lastTriggeredAt.clear();
}
