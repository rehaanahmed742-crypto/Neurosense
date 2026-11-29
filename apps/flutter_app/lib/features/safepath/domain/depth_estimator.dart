import 'dart:math' as math;

import 'package:flutter/foundation.dart';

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

/// Relative vertical discontinuity cue for stairs / drop-offs.
///
/// MiDaS returns *relative inverse disparity*, not metric depth. A sudden
/// drop in disparity toward the bottom of the frame is consistent with a step
/// down or drop-off, but is never a guarantee — always confirm with a cane.
@immutable
class DropoffAnalysis {
  const DropoffAnalysis({
    required this.hasDropoff,
    required this.severity,
    required this.upperMean,
    required this.lowerMean,
  });

  const DropoffAnalysis.none()
      : hasDropoff = false,
        severity = 0.0,
        upperMean = 0.0,
        lowerMean = 0.0;

  final bool hasDropoff;

  /// `[0, 1]` strength of the vertical disparity discontinuity.
  final double severity;

  /// Normalized relative disparity of the upper vs lower central bands.
  final double upperMean;
  final double lowerMean;

  String get label => hasDropoff
      ? 'Stairs or drop-off cue ahead (relative, not measured metres)'
      : 'No vertical drop-off cue';
}

/// Detects a relative disparity collapse in the lower central image band.
DropoffAnalysis analyzeDropoff(
  List<double> grid, {
  required int width,
  required int height,
  double minDifference = 0.18,
}) {
  if (width <= 0 || height < 8 || grid.length != width * height) {
    return const DropoffAnalysis.none();
  }
  var minVal = double.infinity;
  var maxVal = double.negativeInfinity;
  for (final raw in grid) {
    final v = raw.isFinite ? raw : 0.0;
    if (v < minVal) minVal = v;
    if (v > maxVal) maxVal = v;
  }
  final range = maxVal - minVal;
  if (range < 1e-6) return const DropoffAnalysis.none();

  // Central 60% of the frame; upper band 40-60%, lower band 75-95%.
  final xStart = (width * 0.2).floor();
  final xEnd = math.max(xStart + 1, (width * 0.8).ceil());
  final uStart = (height * 0.40).floor();
  final uEnd = math.max(uStart + 1, (height * 0.60).ceil());
  final lStart = (height * 0.75).floor();
  final lEnd = math.max(lStart + 1, (height * 0.95).ceil());

  double bandMean(int y0, int y1) {
    var sum = 0.0;
    var count = 0;
    for (var y = y0; y < y1 && y < height; y++) {
      for (var x = xStart; x < xEnd && x < width; x++) {
        final raw = grid[y * width + x];
        sum += raw.isFinite ? ((raw - minVal) / range).clamp(0.0, 1.0) : 0.0;
        count++;
      }
    }
    return count == 0 ? 0.0 : sum / count;
  }

  final upper = bandMean(uStart, uEnd);
  final lower = bandMean(lStart, lEnd);
  final difference = upper - lower;
  final hasDropoff = difference >= minDifference && upper >= 0.40;
  return DropoffAnalysis(
    hasDropoff: hasDropoff,
    severity: hasDropoff ? (difference / 0.5).clamp(0.0, 1.0) : 0.0,
    upperMean: upper,
    lowerMean: lower,
  );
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
    this.dropoff = const DropoffAnalysis.none(),
    this.isMetric = false,
    this.metricDepthGrid = const <double>[],
    this.metricSummary,
  });

  final int width;
  final int height;
  final List<double> disparityGrid;
  final DepthZoneSummary zoneSummary;

  /// Normalized scene luminance `[0, 1]` for low-light caution flagging.
  final double meanLuma;
  final int inferenceMs;

  /// Relative stairs/drop-off cue from the vertical disparity gradient.
  final DropoffAnalysis dropoff;

  final bool isMetric;
  final List<double> metricDepthGrid;
  final MetricDepthSummary? metricSummary;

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
    if (dropoff.hasDropoff) {
      return 'Stairs or drop-off ahead. Deep after. Relative depth cue only, '
          'not measured in meters — confirm with your mobility aid.';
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

/// Per-zone metric depth summary (metres). Lower is closer.
@immutable
class MetricDepthSummary {
  const MetricDepthSummary({
    required this.leftMeters,
    required this.centerMeters,
    required this.rightMeters,
    required this.nearestMeters,
    required this.dominantZone,
    required this.lowContrast,
    this.dropoff = const DropoffAnalysis.none(),
  });

  final double leftMeters;
  final double centerMeters;
  final double rightMeters;
  final double nearestMeters;
  final DepthZone dominantZone;
  final bool lowContrast;
  final DropoffAnalysis dropoff;
}

/// Detects a metric drop-off: lower central band significantly farther than upper.
DropoffAnalysis analyzeMetricDropoff(
  List<double> grid, {
  required int width,
  required int height,
  double minDifference = 0.5,
}) {
  if (width <= 0 || height < 8 || grid.length != width * height) {
    return const DropoffAnalysis.none();
  }
  final xStart = (width * 0.2).floor();
  final xEnd = math.max(xStart + 1, (width * 0.8).ceil());
  final uStart = (height * 0.40).floor();
  final uEnd = math.max(uStart + 1, (height * 0.60).ceil());
  final lStart = (height * 0.75).floor();
  final lEnd = math.max(lStart + 1, (height * 0.95).ceil());

  double bandMean(int y0, int y1) {
    var sum = 0.0;
    var count = 0;
    for (var y = y0; y < y1 && y < height; y++) {
      for (var x = xStart; x < xEnd && x < width; x++) {
        final v = grid[y * width + x];
        if (v.isFinite && v > 0 && v < 100) {
          sum += v;
          count++;
        }
      }
    }
    return count == 0 ? 0.0 : sum / count;
  }

  final upper = bandMean(uStart, uEnd);
  final lower = bandMean(lStart, lEnd);
  final difference = lower - upper;
  final hasDropoff = difference >= minDifference && upper > 0 && upper <= 8.0;
  return DropoffAnalysis(
    hasDropoff: hasDropoff,
    severity: hasDropoff ? (difference / 2.0).clamp(0.0, 1.0) : 0.0,
    upperMean: upper,
    lowerMean: lower,
  );
}

/// Summarizes a metric depth grid (metres) into per-zone nearest distances.
MetricDepthSummary summarizeMetricDepthGrid(
  List<double> grid, {
  required int width,
  required int height,
  double minValid = 0.1,
  double maxValid = 20.0,
  double lowContrastRange = 0.5,
}) {
  if (width <= 0 || height <= 0 || grid.length != width * height) {
    throw ArgumentError('Invalid metric depth grid: width=$width height=$height length=${grid.length}');
  }
  var minVal = double.infinity;
  var maxVal = double.negativeInfinity;
  for (final raw in grid) {
    if (raw.isFinite && raw >= minValid && raw <= maxValid) {
      if (raw < minVal) minVal = raw;
      if (raw > maxVal) maxVal = raw;
    }
  }
  if (!minVal.isFinite) {
    minVal = 0.0;
    maxVal = 0.0;
  }
  final range = maxVal - minVal;
  final lowContrast = range < lowContrastRange;

  final yStart = math.max(0, (height * 0.15).floor());
  final yEnd = math.min(height, math.max(yStart + 1, (height * 0.85).ceil()));

  final leftVals = <double>[];
  final centerVals = <double>[];
  final rightVals = <double>[];

  for (var y = yStart; y < yEnd; y++) {
    for (var x = 0; x < width; x++) {
      final raw = grid[y * width + x];
      if (!raw.isFinite || raw < minValid || raw > maxValid) continue;
      if (x < width / 3) {
        leftVals.add(raw);
      } else if (x >= (width * 2) / 3) {
        rightVals.add(raw);
      } else {
        centerVals.add(raw);
      }
    }
  }

  double zoneNearest(List<double> vals) {
    if (vals.isEmpty) return maxValid;
    final sorted = List<double>.from(vals)..sort();
    // 10th percentile ~ nearest surface.
    final idx = ((sorted.length - 1) * 0.10).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  final leftM = zoneNearest(leftVals);
  final centerM = zoneNearest(centerVals);
  final rightM = zoneNearest(rightVals);
  final nearest = math.min(leftM, math.min(centerM, rightM));

  DepthZone dominant = DepthZone.clear;
  if (!lowContrast && nearest < maxValid) {
    final ranked = <(DepthZone, double)>[
      (DepthZone.center, centerM),
      (DepthZone.left, leftM),
      (DepthZone.right, rightM),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final best = ranked[0];
    final second = ranked[1];
    if (best.$2 <= 2.5 && (second.$2 - best.$2 >= 0.15 || best.$1 == DepthZone.center)) {
      dominant = best.$1;
    }
  }

  return MetricDepthSummary(
    leftMeters: leftM,
    centerMeters: centerM,
    rightMeters: rightM,
    nearestMeters: nearest,
    dominantZone: dominant,
    lowContrast: lowContrast,
    dropoff: analyzeMetricDropoff(grid, width: width, height: height),
  );
}
