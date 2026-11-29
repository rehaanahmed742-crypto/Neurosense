import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/depth_estimator.dart';

class MethodChannelMetricDepthEstimator implements DepthEstimator {
  MethodChannelMetricDepthEstimator({MethodChannel? channel, this.variant = 'indoor'})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.neurosense.neurosense_x/metric_depth';

  final String variant;
  final MethodChannel _channel;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('Metric depth estimation requires Android.');
    }
    await _channel.invokeMethod<bool>('initialize', <String, Object?>{'variant': variant});
    _initialized = true;
  }

  @override
  Future<DepthEstimationResult> estimateFile(String imagePath) async {
    if (!_initialized) {
      await initialize();
    }
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'estimateFile',
      <String, Object?>{'path': imagePath, 'variant': variant},
    );
    if (raw == null) {
      throw StateError('Empty metric depth response from native channel.');
    }
    final width = (raw['width'] as num?)?.toInt() ?? 0;
    final height = (raw['height'] as num?)?.toInt() ?? 0;
    final depthRaw = raw['depthMeters'] as List<dynamic>? ?? const [];
    final grid = <double>[
      for (final item in depthRaw)
        (item is num && item.isFinite) ? item.toDouble() : 0.0,
    ];
    final meanLuma = ((raw['meanLuma'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    final inferenceMs = (raw['inferenceMs'] as num?)?.toInt() ?? 0;
    final summary = summarizeMetricDepthGrid(grid, width: width, height: height);
    return DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: const <double>[],
      zoneSummary: const DepthZoneSummary(
        leftP90: 0,
        centerP90: 0,
        rightP90: 0,
        minDisparity: 0,
        maxDisparity: 0,
        dominantZone: DepthZone.clear,
        lowContrast: true,
      ),
      meanLuma: meanLuma,
      inferenceMs: inferenceMs,
      dropoff: summary.dropoff,
      isMetric: true,
      metricDepthGrid: grid,
      metricSummary: summary,
    );
  }

  @override
  Future<void> dispose() async {
    if (!_initialized) return;
    _initialized = false;
    try {
      await _channel.invokeMethod<bool>('dispose');
    } catch (_) {}
  }
}
