import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/safepath/domain/depth_estimator.dart';

void main() {
  test('summarizeMetricDepthGrid picks nearest center obstacle', () {
    const width = 9;
    const height = 9;
    final grid = List<double>.filled(width * height, 5.0);
    // Close obstacle in center column, rows 2..6.
    for (var y = 2; y < 7; y++) {
      for (var x = 3; x < 6; x++) {
        grid[y * width + x] = 0.9;
      }
    }
    final summary = summarizeMetricDepthGrid(grid, width: width, height: height);
    expect(summary.lowContrast, isFalse);
    expect(summary.centerMeters, lessThan(1.2));
    expect(summary.nearestMeters, lessThan(1.2));
    expect(summary.dominantZone, DepthZone.center);
  });

  test('summarizeMetricDepthGrid flags flat scenes as low contrast', () {
    const width = 6;
    const height = 6;
    final grid = List<double>.filled(width * height, 4.0);
    final summary = summarizeMetricDepthGrid(grid, width: width, height: height);
    expect(summary.lowContrast, isTrue);
    expect(summary.dominantZone, DepthZone.clear);
  });

  test('analyzeMetricDropoff detects a step down', () {
    const width = 12;
    const height = 12;
    final grid = List<double>.filled(width * height, 2.0);
    // Lower band much farther (drop-off).
    for (var y = 9; y < 12; y++) {
      for (var x = 3; x < 9; x++) {
        grid[y * width + x] = 6.0;
      }
    }
    final dropoff = analyzeMetricDropoff(grid, width: width, height: height);
    expect(dropoff.hasDropoff, isTrue);
    expect(dropoff.severity, greaterThan(0.2));
  });

  test('summarizeMetricDepthGrid rejects invalid dimensions', () {
    expect(
      () => summarizeMetricDepthGrid([1.0, 2.0], width: 3, height: 3),
      throwsArgumentError,
    );
  });

  test('DepthEstimationResult metric fields default for relative results', () {
    const width = 4;
    const height = 4;
    final grid = List<double>.filled(width * height, 10.0);
    final summary = summarizeDisparityGrid(grid, width: width, height: height);
    final result = DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: grid,
      zoneSummary: summary,
      meanLuma: 0.5,
      inferenceMs: 10,
    );
    expect(result.isMetric, isFalse);
    expect(result.metricSummary, isNull);
    expect(result.metricDepthGrid, isEmpty);
  });
}
