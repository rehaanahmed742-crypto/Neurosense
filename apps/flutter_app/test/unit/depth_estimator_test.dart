import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/safepath/domain/depth_estimator.dart';

void main() {
  test('summarizeDisparityGrid detects dominant right zone without metric claims', () {
    const width = 9;
    const height = 9;
    final grid = List<double>.filled(width * height, 50.0);
    // Boost right-side central band disparity (relatively closer surface).
    for (var y = 2; y < 7; y++) {
      for (var x = 6; x < 9; x++) {
        grid[y * width + x] = 450.0;
      }
    }

    final summary = summarizeDisparityGrid(grid, width: width, height: height);
    expect(summary.lowContrast, isFalse);
    expect(summary.dominantZone, DepthZone.right);
    expect(summary.rightP90, greaterThan(0.9));
    expect(summary.leftP90, lessThan(0.1));

    final result = DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: grid,
      zoneSummary: summary,
      meanLuma: 0.45,
      inferenceMs: 28,
    );
    expect(result.isLowLight, isFalse);
    expect(result.isUncertain, isFalse);
    final voice = result.accessibleSummary();
    expect(voice.toLowerCase(), contains('right'));
    expect(voice.toLowerCase(), contains('not distance in meters'));
  });

  test('summarizeDisparityGrid flags low contrast uniform frames', () {
    const width = 6;
    const height = 6;
    final grid = List<double>.filled(width * height, 120.0);

    final summary = summarizeDisparityGrid(grid, width: width, height: height);
    expect(summary.lowContrast, isTrue);
    expect(summary.dominantZone, DepthZone.clear);
  });

  test('DepthEstimationResult flags dark scenes as uncertain', () {
    const width = 6;
    const height = 6;
    final grid = List<double>.generate(width * height, (i) => (i * 20).toDouble());
    final summary = summarizeDisparityGrid(grid, width: width, height: height);

    final darkResult = DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: grid,
      zoneSummary: summary,
      meanLuma: 0.03,
      inferenceMs: 25,
    );
    expect(darkResult.isLowLight, isTrue);
    expect(darkResult.isUncertain, isTrue);
    expect(darkResult.accessibleSummary().toLowerCase(), contains('dark'));
  });

  test('summarizeDisparityGrid rejects invalid grid dimensions', () {
    expect(
      () => summarizeDisparityGrid([1.0, 2.0], width: 3, height: 3),
      throwsArgumentError,
    );
  });
}
