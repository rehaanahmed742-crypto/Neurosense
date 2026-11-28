import 'dart:math' as math;
import 'dart:typed_data';

/// Ambient light buckets derived from camera luminance.
enum LightCondition {
  veryDark,
  dim,
  indoorNormal,
  bright,
}

/// Result from center-patch light level and accessible color classification.
class LightAndColorResult {
  const LightAndColorResult({
    required this.meanLuminance,
    required this.lightCondition,
    required this.lightCue,
    required this.colorName,
    required this.averageRed,
    required this.averageGreen,
    required this.averageBlue,
    required this.sampleCount,
  });

  /// Mean relative luminance normalized to `0.0..1.0`.
  final double meanLuminance;
  final LightCondition lightCondition;
  final String lightCue;
  final String colorName;
  final int averageRed;
  final int averageGreen;
  final int averageBlue;
  final int sampleCount;

  String get spokenSummary => '$lightCue. Center color looks $colorName.';
}

/// Analyzes RGB or YUV420 center camera patches for ambient light level and
/// accessible clothing/object color names.
abstract final class PixelColorLightAnalyzer {
  /// Analyzes flat `[r, g, b, r, g, b, ...]` triplets.
  static LightAndColorResult analyzeRgbSamples(List<int> rgbTriplets) {
    final sampleCount = rgbTriplets.length ~/ 3;
    if (sampleCount <= 0) {
      return const LightAndColorResult(
        meanLuminance: 0.0,
        lightCondition: LightCondition.veryDark,
        lightCue: 'Room lights appear off or very dark',
        colorName: 'Black',
        averageRed: 0,
        averageGreen: 0,
        averageBlue: 0,
        sampleCount: 0,
      );
    }

    var sumR = 0;
    var sumG = 0;
    var sumB = 0;
    var sumLuminance = 0.0;

    for (var i = 0; i < sampleCount; i++) {
      final base = i * 3;
      final r = rgbTriplets[base].clamp(0, 255);
      final g = rgbTriplets[base + 1].clamp(0, 255);
      final b = rgbTriplets[base + 2].clamp(0, 255);
      sumR += r;
      sumG += g;
      sumB += b;
      sumLuminance += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
    }

    final avgR = (sumR / sampleCount).round().clamp(0, 255);
    final avgG = (sumG / sampleCount).round().clamp(0, 255);
    final avgB = (sumB / sampleCount).round().clamp(0, 255);
    final meanLuminance = (sumLuminance / sampleCount).clamp(0.0, 1.0);

    final (condition, cue) = _classifyLight(meanLuminance);
    final colorName = classifyRgbColorName(avgR, avgG, avgB);

    return LightAndColorResult(
      meanLuminance: meanLuminance,
      lightCondition: condition,
      lightCue: cue,
      colorName: colorName,
      averageRed: avgR,
      averageGreen: avgG,
      averageBlue: avgB,
      sampleCount: sampleCount,
    );
  }

  /// Samples the center patch of planar/semi-planar YUV420 camera planes.
  static LightAndColorResult analyzeYuvCenterPatch(
    Uint8List yPlane,
    Uint8List uPlane,
    Uint8List vPlane, {
    required int width,
    required int height,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
    double centerFraction = 0.25,
    int sampleStep = 4,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        yRowStride <= 0 ||
        uvRowStride <= 0 ||
        uvPixelStride <= 0 ||
        yPlane.isEmpty ||
        uPlane.isEmpty ||
        vPlane.isEmpty) {
      return analyzeRgbSamples(const []);
    }

    final clampedFraction = centerFraction.clamp(0.05, 1.0);
    final step = math.max(1, sampleStep);
    final patchWidth = math.max(1, (width * clampedFraction).round());
    final patchHeight = math.max(1, (height * clampedFraction).round());
    final startX = math.max(0, (width - patchWidth) ~/ 2);
    final endX = math.min(width, startX + patchWidth);
    final startY = math.max(0, (height - patchHeight) ~/ 2);
    final endY = math.min(height, startY + patchHeight);

    final rgbTriplets = <int>[];
    for (var y = startY; y < endY; y += step) {
      for (var x = startX; x < endX; x += step) {
        final yIdx = y * yRowStride + x;
        final uvIdx = (y ~/ 2) * uvRowStride + (x ~/ 2) * uvPixelStride;
        if (yIdx >= yPlane.length ||
            uvIdx >= uPlane.length ||
            uvIdx >= vPlane.length) {
          continue;
        }
        final yVal = yPlane[yIdx];
        final uVal = uPlane[uvIdx] - 128;
        final vVal = vPlane[uvIdx] - 128;

        final r = (yVal + 1.402 * vVal).round().clamp(0, 255);
        final g =
            (yVal - 0.344136 * uVal - 0.714136 * vVal).round().clamp(0, 255);
        final b = (yVal + 1.772 * uVal).round().clamp(0, 255);
        rgbTriplets
          ..add(r)
          ..add(g)
          ..add(b);
      }
    }

    return analyzeRgbSamples(rgbTriplets);
  }

  /// Maps an RGB triplet (`0..255`) via HSV into an accessible color label.
  static String classifyRgbColorName(int r, int g, int b) {
    final rn = r.clamp(0, 255) / 255.0;
    final gn = g.clamp(0, 255) / 255.0;
    final bn = b.clamp(0, 255) / 255.0;

    final maxC = math.max(rn, math.max(gn, bn));
    final minC = math.min(rn, math.min(gn, bn));
    final delta = maxC - minC;

    final value = maxC;
    final saturation = maxC == 0.0 ? 0.0 : delta / maxC;

    var hue = 0.0;
    if (delta > 1e-6) {
      if (maxC == rn) {
        hue = 60.0 * (((gn - bn) / delta) % 6.0);
      } else if (maxC == gn) {
        hue = 60.0 * (((bn - rn) / delta) + 2.0);
      } else {
        hue = 60.0 * (((rn - gn) / delta) + 4.0);
      }
      if (hue < 0.0) hue += 360.0;
    }

    if (value < 0.16) return 'Black';
    if (saturation < 0.15) {
      return value >= 0.82 ? 'White' : 'Gray';
    }

    // Reds & Pinks
    if (hue < 16.0 || hue >= 342.0) {
      if (value >= 0.68 && saturation < 0.55) return 'Pink';
      if (value < 0.42 && hue >= 10.0) return 'Brown';
      return 'Crimson red';
    }

    // Oranges & Browns
    if (hue < 42.0) {
      if (value < 0.56 || (saturation < 0.68 && value < 0.65)) {
        return 'Brown';
      }
      return 'Orange';
    }

    // Yellows & Olive tones
    if (hue < 68.0) {
      if (hue >= 56.0 && value < 0.62) {
        return 'Olive green';
      }
      return 'Yellow';
    }

    // Greens & Olive greens
    if (hue < 165.0) {
      if (hue < 110.0 || value < 0.60 || saturation < 0.55) {
        return 'Olive green';
      }
      return 'Green';
    }

    // Blues
    if (hue < 258.0) {
      if (value < 0.60) return 'Dark blue';
      if (saturation < 0.68 || hue < 210.0) return 'Light blue';
      return 'Dark blue';
    }

    // Purples & Magentas
    if (hue < 318.0) {
      if (hue >= 295.0 && value >= 0.72 && saturation < 0.60) {
        return 'Pink';
      }
      return 'Purple';
    }

    // Rose / Pink
    if (value >= 0.52) return 'Pink';
    return 'Purple';
  }

  static (LightCondition, String) _classifyLight(double luminance) {
    if (luminance < 0.12) {
      return (LightCondition.veryDark, 'Room lights appear off or very dark');
    }
    if (luminance < 0.30) {
      return (LightCondition.dim, 'Lighting is dim');
    }
    if (luminance < 0.72) {
      return (LightCondition.indoorNormal, 'Indoor lighting looks normal');
    }
    return (LightCondition.bright, 'Lighting is bright');
  }
}

/// High-priority structured highlights extracted from raw OCR text.
class OcrImportantHighlights {
  const OcrImportantHighlights({
    required this.expiryDates,
    required this.dosages,
    required this.pricesAndAmounts,
    required this.banknoteHints,
  });

  final List<String> expiryDates;
  final List<String> dosages;
  final List<String> pricesAndAmounts;
  final List<String> banknoteHints;

  bool get hasHighlights =>
      expiryDates.isNotEmpty ||
      dosages.isNotEmpty ||
      pricesAndAmounts.isNotEmpty ||
      banknoteHints.isNotEmpty;

  /// Spoken-first summary of critical highlights (currency/banknote, expiry,
  /// dosage, and price) ready to prepend or announce before full OCR text.
  String get spokenHighlightsSummary {
    if (!hasHighlights) return '';
    final parts = <String>[
      if (banknoteHints.isNotEmpty)
        'Banknote detected: ${banknoteHints.join(', ')}.',
      if (expiryDates.isNotEmpty) 'Expiry: ${expiryDates.join(', ')}.',
      if (dosages.isNotEmpty) 'Dosage: ${dosages.join(', ')}.',
      if (pricesAndAmounts.isNotEmpty)
        'Amount: ${pricesAndAmounts.join(', ')}.',
    ];
    return parts.join(' ');
  }
}

/// Extracts medicine expiry dates, dosages, prices/MRPs, and banknote text
/// markers from raw OCR output.
abstract final class OcrHighlightsExtractor {
  static final RegExp _mfgExpPattern = RegExp(
    r'\bMFG\s*[/&]\s*EXP\s*[:.\-]?\s*\d{1,2}[/\-.]\d{2,4}(?:\s*[/,\-&]\s*\d{1,2}[/\-.]\d{2,4})?',
    caseSensitive: false,
  );

  static final RegExp _expiryPattern = RegExp(
    r'\b(?:EXPIRY(?:\s+DATE)?|EXP|USE\s+BEFORE|USE\s+BY|BEST\s+BEFORE|BBD)\s*[:.\-]?\s*(?:\d{1,2}[/\-.]\d{2,4}(?:[/\-.]\d{2,4})?|(?:JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|SEPT|OCT|NOV|DEC)[A-Z]*[\s\-./,]+\d{2,4}|\d{1,2}\s+(?:MONTHS?|YEARS?))',
    caseSensitive: false,
  );

  static final RegExp _dosageQuantityPattern = RegExp(
    r'\b\d+(?:\.\d+)?\s*(?:mg|mcg|µg|ug|ml|iu|tablets?|tabs?|capsules?|caps?|drops?|puffs?|teaspoons?|tsp|tbsp|g)\b',
    caseSensitive: false,
  );

  static final RegExp _dosageFrequencyPattern = RegExp(
    r'\b(?:(?:once|twice|thrice)\s+(?:daily|a\s+day)|\d+\s+times\s+(?:daily|a\s+day)|every\s+\d+\s+hours?)\b',
    caseSensitive: false,
  );

  static final RegExp _currencyAmountPattern = RegExp(
    r'(?:₹|\$|€|£|\b(?:Rs\.?|INR|USD|EUR|GBP))\s*\d+(?:,\d{2,3})*(?:\.\d{1,2})?',
    caseSensitive: false,
  );

  static final RegExp _labeledAmountPattern = RegExp(
    r'\b(?:MRP|Grand\s+Total|Subtotal|Net\s+Payable|Amount\s+Due|Total|Price|Amount)\s*[:.\-]?\s*(?:₹|\$|€|£|Rs\.?|INR|USD)?\s*\d+(?:,\d{2,3})*(?:\.\d{1,2})?',
    caseSensitive: false,
  );

  static final RegExp _banknotePattern = RegExp(
    r'\b(?:Reserve\s+Bank\s+of\s+India|Bharatiya\s+Reserve\s+Bank|Guaranteed\s+by\s+the\s+Central\s+Government|Federal\s+Reserve\s+Note|(?:Ten|Twenty|Fifty|One\s+Hundred|Two\s+Hundred|Five\s+Hundred|Two\s+Thousand)\s+Rupees|(?:One|Two|Five|Ten|Twenty|Fifty|One\s+Hundred)\s+Dollars)\b',
    caseSensitive: false,
  );

  /// Extracts structured highlights from [rawText].
  static OcrImportantHighlights extract(String rawText) {
    final normalized = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) {
      return const OcrImportantHighlights(
        expiryDates: [],
        dosages: [],
        pricesAndAmounts: [],
        banknoteHints: [],
      );
    }

    final expiryDates = _collectMatches(
      normalized,
      [_mfgExpPattern, _expiryPattern],
      suppressContainedInPrevious: true,
    );
    final dosages = _collectMatches(
      normalized,
      [_dosageQuantityPattern, _dosageFrequencyPattern],
    );
    final pricesAndAmounts = _collectMatches(
      normalized,
      [_labeledAmountPattern, _currencyAmountPattern],
      suppressContainedInPrevious: true,
    );
    final banknoteHints = _collectMatches(
      normalized,
      [_banknotePattern],
    );

    return OcrImportantHighlights(
      expiryDates: expiryDates,
      dosages: dosages,
      pricesAndAmounts: pricesAndAmounts,
      banknoteHints: banknoteHints,
    );
  }

  static List<String> _collectMatches(
    String text,
    List<RegExp> patterns, {
    bool suppressContainedInPrevious = false,
  }) {
    final results = <String>[];
    final seenLower = <String>{};

    for (final pattern in patterns) {
      for (final match in pattern.allMatches(text)) {
        final raw = match.group(0)?.trim() ?? '';
        if (raw.isEmpty) continue;
        final lower = raw.toLowerCase();
        if (seenLower.contains(lower)) continue;
        if (suppressContainedInPrevious &&
            results.any((existing) => existing.toLowerCase().contains(lower))) {
          continue;
        }
        seenLower.add(lower);
        results.add(raw);
      }
    }

    return List.unmodifiable(results);
  }
}

/// Advisory-only pedestrian / traffic signal states.
enum CrosswalkSignalState {
  walkGreen,
  stopRed,
  cautionYellow,
  none,
}

/// Explicit advisory-only cue for pedestrian signals and crosswalks.
class TrafficSignalAdvisory {
  const TrafficSignalAdvisory({
    required this.state,
    required this.label,
    this.advisoryDisclaimer = defaultDisclaimer,
  });

  static const String defaultDisclaimer =
      'Advisory only — never rely on camera cues alone to cross streets; verify traffic aurally and with mobility aids.';

  final CrosswalkSignalState state;
  final String label;
  final String advisoryDisclaimer;

  bool get hasSignal => state != CrosswalkSignalState.none;

  /// Classifies open-vocabulary detections and an optional RGB `[r, g, b]` hint
  /// into an advisory-only [TrafficSignalAdvisory].
  static TrafficSignalAdvisory analyze(
    Iterable<String> detectedLabels, {
    List<int>? rgbHint,
  }) {
    final normalized = detectedLabels
        .map((label) => label.trim().toLowerCase())
        .where((label) => label.isNotEmpty)
        .toList(growable: false);

    if (normalized.isEmpty && (rgbHint == null || rgbHint.length < 3)) {
      return const TrafficSignalAdvisory(
        state: CrosswalkSignalState.none,
        label: 'No traffic signal detected',
      );
    }

    final hasStopCue = normalized.any(_isStopLabel);
    if (hasStopCue) {
      final matched = normalized.firstWhere(_isStopLabel);
      final label = matched.contains('stop sign')
          ? 'Stop sign detected'
          : 'Red stop signal detected';
      return TrafficSignalAdvisory(
        state: CrosswalkSignalState.stopRed,
        label: label,
      );
    }

    final colorHint = _classifySignalRgbHint(rgbHint);
    final hasWalkCue = normalized.any(_isWalkLabel);
    if (hasWalkCue) {
      if (colorHint == CrosswalkSignalState.stopRed) {
        return const TrafficSignalAdvisory(
          state: CrosswalkSignalState.stopRed,
          label: 'Red light cue overrides walk label — stop',
        );
      }
      return const TrafficSignalAdvisory(
        state: CrosswalkSignalState.walkGreen,
        label: 'Green / walk signal detected',
      );
    }

    final hasYellowOrCrosswalk = normalized.any(_isCautionOrCrosswalkLabel);
    if (hasYellowOrCrosswalk) {
      final hasGenericTrafficLight =
          normalized.any((l) => l.contains('traffic light'));
      if (hasGenericTrafficLight && colorHint != CrosswalkSignalState.none) {
        return switch (colorHint) {
          CrosswalkSignalState.stopRed => const TrafficSignalAdvisory(
              state: CrosswalkSignalState.stopRed,
              label: 'Red traffic light cue detected',
            ),
          CrosswalkSignalState.walkGreen => const TrafficSignalAdvisory(
              state: CrosswalkSignalState.walkGreen,
              label: 'Green traffic light cue detected',
            ),
          CrosswalkSignalState.cautionYellow => const TrafficSignalAdvisory(
              state: CrosswalkSignalState.cautionYellow,
              label: 'Caution traffic light cue detected',
            ),
          CrosswalkSignalState.none => const TrafficSignalAdvisory(
              state: CrosswalkSignalState.cautionYellow,
              label: 'Traffic light or crosswalk detected — use caution',
            ),
        };
      }
      final isCrosswalkOnly =
          normalized.any((l) => l.contains('crosswalk') || l.contains('crossing'));
      return TrafficSignalAdvisory(
        state: CrosswalkSignalState.cautionYellow,
        label: isCrosswalkOnly
            ? 'Crosswalk detected — proceed with caution'
            : 'Caution traffic signal detected',
      );
    }

    return const TrafficSignalAdvisory(
      state: CrosswalkSignalState.none,
      label: 'No traffic signal detected',
    );
  }

  static bool _isStopLabel(String label) =>
      label.contains('red traffic light') ||
      label.contains('red light') ||
      label.contains('stop sign') ||
      label.contains("don't walk") ||
      label.contains('do not walk') ||
      label.contains('pedestrian stop');

  static bool _isWalkLabel(String label) =>
      label.contains('green traffic light') ||
      label.contains('green light') ||
      label.contains('pedestrian walk signal') ||
      label.contains('walk signal') ||
      label.contains('walk sign');

  static bool _isCautionOrCrosswalkLabel(String label) =>
      label.contains('yellow traffic light') ||
      label.contains('amber traffic light') ||
      label.contains('yellow light') ||
      label.contains('flashing hand') ||
      label.contains('crosswalk') ||
      label.contains('zebra crossing') ||
      label.contains('pedestrian crossing') ||
      label.contains('traffic light');

  static CrosswalkSignalState _classifySignalRgbHint(List<int>? rgbHint) {
    if (rgbHint == null || rgbHint.length < 3) {
      return CrosswalkSignalState.none;
    }
    final r = rgbHint[0].clamp(0, 255);
    final g = rgbHint[1].clamp(0, 255);
    final b = rgbHint[2].clamp(0, 255);

    if (r >= 150 && g >= 130 && b < 90 && (r - g).abs() <= 70) {
      return CrosswalkSignalState.cautionYellow;
    }
    if (r >= 150 && r > g * 1.35 && r > b * 1.35) {
      return CrosswalkSignalState.stopRed;
    }
    if (g >= 130 && g > r * 1.25 && g > b * 1.15) {
      return CrosswalkSignalState.walkGreen;
    }
    return CrosswalkSignalState.none;
  }
}
