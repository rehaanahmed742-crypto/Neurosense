import 'dart:math' as math;

/// Coarse relative prominence zone across the horizontal field of view.
///
/// Values reflect **relative inverse depth disparity** within a single image,
/// never calibrated metric distance (meters/feet) or collision guarantees.
enum DepthZone { clear, left, center, right }

/// Per-zone relative disparity summary computed from a disparity grid.
class DepthZoneSummary {
  const DepthZoneSummary({
    required this.leftP90,
    required this.centerP90,
    required this.rightP90,
    required this.minDisparity,
    required this.maxDisparity,
    required this.dominantZone,
    required this.lowContrast,
  });

  /// Normalized `[0, 1]` 90th-percentile relative disparity in each horizontal third.
  final double leftP90;
  final double centerP90;
  final double rightP90;

  /// Raw model output bounds across the evaluated grid.
  final double minDisparity;
  final double maxDisparity;

  final DepthZone dominantZone;

  /// True when disparity dynamic range is too flat to distinguish foreground vs background.
  final bool lowContrast;

  double get dynamicRange => maxDisparity - minDisparity;

  String dominantZoneLabel() => switch (dominantZone) {
        DepthZone.left => 'Left',
        DepthZone.center => 'Ahead / Center',
        DepthZone.right => 'Right',
        DepthZone.clear => 'Balanced / Low contrast',
      };
}

/// Output of a single monocular depth estimation pass.
class DepthEstimationResult {
  const DepthEstimationResult({
    required this.width,
    required this.height,
    required this.disparityGrid,
    required this.zoneSummary,
    required this.meanLuma,
    required this.inferenceMs,
  });

  final int width;
  final int height;
  final List<double> disparityGrid;
  final DepthZoneSummary zoneSummary;

  /// Normalized scene luminance `[0, 1]` for low-light caution flagging.
  final double meanLuma;
  final int inferenceMs;

  bool get isLowLight => meanLuma < 0.08;
  bool get isUncertain => isLowLight || zoneSummary.lowContrast;

  /// Honest spoken/accessible summary without any metric distance or safety guarantee.
  String accessibleSummary() {
    if (isLowLight) {
      return 'Scene appears very dark; relative depth cues may be unreliable. '
          'Use your mobility aid.';
    }
    if (zoneSummary.lowContrast) {
      return 'Low depth contrast across the frame; surfaces appear uniform or ambiguous. '
          'Relative depth only — verify with your mobility aid.';
    }
    final zoneText = switch (zoneSummary.dominantZone) {
      DepthZone.left => 'Stronger close-range surface prominence on the left side of the frame.',
      DepthZone.center => 'Stronger close-range surface prominence ahead in the center of the frame.',
      DepthZone.right => 'Stronger close-range surface prominence on the right side of the frame.',
      DepthZone.clear => 'No single side shows strongly elevated foreground prominence.',
    };
    return '$zoneText Relative disparity only, not distance in meters.';
  }
}

/// Domain interface for on-device monocular relative depth estimators.
abstract class DepthEstimator {
  Future<void> initialize();
  Future<DepthEstimationResult> estimateFile(String imagePath);
  Future<void> dispose();
}

/// Computes normalized `[0, 1]` left/center/right P90 disparity summaries from
/// a row-major relative inverse depth grid (`higher = relatively closer`).
DepthZoneSummary summarizeDisparityGrid(
  List<double> grid, {
  required int width,
  required int height,
  double minDynamicRange = 15.0,
  double prominenceMargin = 0.08,
  double activeThreshold = 0.55,
}) {
  if (width <= 0 || height <= 0 || grid.length != width * height) {
    throw ArgumentError(
      'Invalid disparity grid: width=$width height=$height length=${grid.length}',
    );
  }

  var minVal = double.infinity;
  var maxVal = double.negativeInfinity;
  for (final raw in grid) {
    final v = raw.isFinite ? raw : 0.0;
    if (v < minVal) minVal = v;
    if (v > maxVal) maxVal = v;
  }
  if (!minVal.isFinite || !maxVal.isFinite) {
    minVal = 0.0;
    maxVal = 0.0;
  }

  final range = maxVal - minVal;
  final lowContrast = range < minDynamicRange;

  // Focus on central vertical band (15%..85%) to reduce ceiling/floor border artifacts.
  final yStart = math.max(0, (height * 0.15).floor());
  final yEnd = math.min(height, math.max(yStart + 1, (height * 0.85).ceil()));

  final leftVals = <double>[];
  final centerVals = <double>[];
  final rightVals = <double>[];

  for (var y = yStart; y < yEnd; y++) {
    for (var x = 0; x < width; x++) {
      final raw = grid[y * width + x];
      final clean = raw.isFinite ? raw : minVal;
      final norm = range > 1e-6 ? ((clean - minVal) / range).clamp(0.0, 1.0) : 0.0;
      if (x < width / 3) {
        leftVals.add(norm);
      } else if (x >= (width * 2) / 3) {
        rightVals.add(norm);
      } else {
        centerVals.add(norm);
      }
    }
  }

  final leftP90 = _percentile(leftVals, 0.90);
  final centerP90 = _percentile(centerVals, 0.90);
  final rightP90 = _percentile(rightVals, 0.90);

  DepthZone dominant = DepthZone.clear;
  if (!lowContrast) {
    final ranked = <(DepthZone, double)>[
      (DepthZone.center, centerP90),
      (DepthZone.left, leftP90),
      (DepthZone.right, rightP90),
    ]..sort((a, b) => b.$2.compareTo(a.$2));

    final best = ranked[0];
    final second = ranked[1];
    if (best.$2 >= activeThreshold &&
        (best.$2 - second.$2 >= prominenceMargin || best.$1 == DepthZone.center)) {
      dominant = best.$1;
    }
  }

  return DepthZoneSummary(
    leftP90: leftP90,
    centerP90: centerP90,
    rightP90: rightP90,
    minDisparity: minVal,
    maxDisparity: maxVal,
    dominantZone: dominant,
    lowContrast: lowContrast,
  );
}

double _percentile(List<double> values, double q) {
  if (values.isEmpty) return 0.0;
  final sorted = List<double>.from(values)..sort();
  final idx = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
  return sorted[idx];
}
