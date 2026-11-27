import 'biosense_entity.dart';
import 'multimodal_fusion.dart';
import 'voice_activity_detector.dart';

/// Deterministic, non-LLM natural-language summarizer over [FusedBioSenseState].
class EnvironmentSummaryEngine {
  const EnvironmentSummaryEngine();

  String summarize(FusedBioSenseState state) {
    final sentences = <String>[];
    final hasVisualMode = state.mode != BioSenseOperatingMode.audioScan;

    if (hasVisualMode) {
      sentences.addAll(_summarizeVisual(state));
    }

    if (state.audioResult != null) {
      final audio = state.audioResult!;
      if (audio.isUncertain || audio.topPrediction == null) {
        sentences.add(
          'Audio scan result was too uncertain to report an animal sound class.',
        );
      } else {
        final label = audio.topPrediction!.label;
        sentences.add(
          hasVisualMode
              ? 'A possible $label sound was also detected.'
              : 'A possible $label sound was detected.',
        );
      }
    }

    if (state.voiceActivity != null) {
      switch (state.voiceActivity!.status) {
        case VoiceActivityStatus.speechDetected:
          sentences.add(
            'Possible human speech activity was detected (speaker count not estimated).',
          );
        case VoiceActivityStatus.uncertain:
          sentences.add(
            'Voice activity detection was uncertain (speaker count not estimated).',
          );
        case VoiceActivityStatus.noSpeech:
          if (!hasVisualMode &&
              (state.audioResult == null || state.audioResult!.isUncertain)) {
            sentences.add('No clear human speech activity was detected.');
          }
      }
    }

    if (!hasVisualMode && sentences.isEmpty) {
      sentences.add(
        state.audioExpired
            ? 'Previous audio scan expired; run a new audio scan for current sound context.'
            : 'No recent audio scan result is available.',
      );
    }

    return sentences.join(' ');
  }

  List<String> _summarizeVisual(FusedBioSenseState state) {
    final visible = state.entities
        .where((e) => e.visibilityStatus == BioSenseVisibilityStatus.visible)
        .toList();

    if (state.counts.totalVisibleEntities == 0 && visible.isEmpty) {
      return const [
        'No supported people or animals were detected in the current camera frame.',
      ];
    }

    // Use rich per-entity posture/position descriptions when entities match visible counts.
    if (visible.isNotEmpty && visible.length >= state.counts.totalVisibleEntities) {
      final hasDetailedPostureOrPosition = visible.any(
        (e) =>
            e.posture != BioSensePosture.unknown ||
            (e.horizontalPosition.isNotEmpty && e.horizontalPosition != 'unknown'),
      );
      if (hasDetailedPostureOrPosition) {
        return _summarizeGroupedEntities(visible);
      }
      return [_summarizeCountsFromEntities(visible)];
    }

    return [_summarizeCountsOnly(state.counts)];
  }

  List<String> _summarizeGroupedEntities(List<BioSenseEntity> visible) {
    final groups = <_EntityGroupKey, int>{};
    for (final entity in visible) {
      final key = _EntityGroupKey(
        modelClass: entity.modelClass,
        posture: entity.posture,
        horizontalPosition: entity.horizontalPosition,
      );
      groups[key] = (groups[key] ?? 0) + 1;
    }

    final sentences = <String>[];
    for (final entry in groups.entries) {
      final key = entry.key;
      final count = entry.value;
      final subject = _countPhrase(count, key.modelClass, capitalize: true);
      final verb = _verbPhrase(count, key.posture);
      final location = _locationPhrase(key.horizontalPosition);
      sentences.add('$subject $verb$location.');
    }
    return sentences;
  }

  String _summarizeCountsFromEntities(List<BioSenseEntity> visible) {
    final classCounts = <String, int>{};
    for (final entity in visible) {
      classCounts[entity.modelClass] = (classCounts[entity.modelClass] ?? 0) + 1;
    }
    final people = classCounts.remove(BioSenseVisualCatalog.personClass) ?? 0;
    final animalEntries = classCounts.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return _formatCountSentence(
      peopleCount: people,
      animalCounts: {for (final e in animalEntries) e.key: e.value},
      totalFallbackAnimals: 0,
    );
  }

  String _summarizeCountsOnly(BioSenseCounts counts) {
    final sortedAnimals = counts.animalCategoryCounts.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final mappedSum = sortedAnimals.fold<int>(0, (sum, e) => sum + e.value);
    final unmappedAnimals =
        counts.visibleAnimals > mappedSum ? counts.visibleAnimals - mappedSum : 0;
    return _formatCountSentence(
      peopleCount: counts.visiblePeople,
      animalCounts: {for (final e in sortedAnimals) e.key: e.value},
      totalFallbackAnimals: unmappedAnimals,
    );
  }

  String _formatCountSentence({
    required int peopleCount,
    required Map<String, int> animalCounts,
    required int totalFallbackAnimals,
  }) {
    final parts = <String>[];
    var totalCount = 0;

    if (peopleCount > 0) {
      parts.add(_countPhrase(peopleCount, BioSenseVisualCatalog.personClass));
      totalCount += peopleCount;
    }
    for (final entry in animalCounts.entries) {
      if (entry.value > 0) {
        parts.add(_countPhrase(entry.value, entry.key));
        totalCount += entry.value;
      }
    }
    if (totalFallbackAnimals > 0) {
      parts.add(_countPhrase(totalFallbackAnimals, 'animal'));
      totalCount += totalFallbackAnimals;
    }

    if (parts.isEmpty) {
      return 'No supported people or animals were detected in the current camera frame.';
    }

    final joined = _joinNaturalList(parts);
    final capitalized = '${joined[0].toUpperCase()}${joined.substring(1)}';
    final verb = totalCount == 1 ? 'is visible' : 'are visible';
    return '$capitalized $verb.';
  }

  String _joinNaturalList(List<String> parts) {
    if (parts.length == 1) return parts.first;
    if (parts.length == 2) return '${parts[0]} and ${parts[1]}';
    return '${parts.sublist(0, parts.length - 1).join(', ')}, and ${parts.last}';
  }

  String _verbPhrase(int count, BioSensePosture posture) {
    final plural = count != 1;
    return switch (posture) {
      BioSensePosture.standing => plural ? 'are standing' : 'is standing',
      BioSensePosture.sitting => plural ? 'are sitting' : 'is sitting',
      BioSensePosture.other ||
      BioSensePosture.unknown =>
        plural ? 'are visible' : 'is visible',
    };
  }

  String _locationPhrase(String horizontalPosition) {
    return switch (horizontalPosition) {
      'left' => ' on the left',
      'right' => ' on the right',
      'center' => ' near the center',
      _ => '',
    };
  }

  String _countPhrase(int count, String rawClass, {bool capitalize = false}) {
    final normalized = BioSenseVisualCatalog.normalizeClass(rawClass);
    final numberWord = _numberWord(count, capitalize: capitalize);
    final noun = _pluralize(normalized, count);
    return '$numberWord $noun';
  }

  String _numberWord(int count, {bool capitalize = false}) {
    const words = <int, String>{
      1: 'one',
      2: 'two',
      3: 'three',
      4: 'four',
      5: 'five',
      6: 'six',
      7: 'seven',
      8: 'eight',
      9: 'nine',
      10: 'ten',
    };
    final word = words[count] ?? '$count';
    if (!capitalize || word.isEmpty) return word;
    return '${word[0].toUpperCase()}${word.substring(1)}';
  }

  String _pluralize(String noun, int count) {
    if (count == 1) return noun;
    if (noun == 'person') return 'people';
    if (noun == 'sheep') return 'sheep';
    if (noun.endsWith('s')) return noun;
    return '${noun}s';
  }
}

class _EntityGroupKey {
  const _EntityGroupKey({
    required this.modelClass,
    required this.posture,
    required this.horizontalPosition,
  });

  final String modelClass;
  final BioSensePosture posture;
  final String horizontalPosition;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _EntityGroupKey &&
          modelClass == other.modelClass &&
          posture == other.posture &&
          horizontalPosition == other.horizontalPosition;

  @override
  int get hashCode => Object.hash(modelClass, posture, horizontalPosition);
}
