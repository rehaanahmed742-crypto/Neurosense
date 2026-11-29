import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/depth_estimator.dart';

/// Android MethodChannel implementation backed by MiDaS v2.1 Small TFLite.
class MethodChannelDepthEstimator implements DepthEstimator {
  MethodChannelDepthEstimator({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.neurosense.neurosense_x/depth';

  final MethodChannel _channel;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('MiDaS TFLite depth estimation requires Android.');
    }
    await _channel.invokeMethod<bool>('initialize');
    _initialized = true;
  }

  @override
  Future<DepthEstimationResult> estimateFile(String imagePath) async {
    if (!_initialized) {
      await initialize();
    }
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'estimateFile',
      <String, Object?>{'path': imagePath},
    );
    if (raw == null) {
      throw StateError('Empty depth response from native MiDaS channel.');
    }
    final width = (raw['width'] as num?)?.toInt() ?? 0;
    final height = (raw['height'] as num?)?.toInt() ?? 0;
    final disparityRaw = raw['disparity'] as List<dynamic>? ?? const [];
    final grid = <double>[
      for (final item in disparityRaw)
        (item is num && item.isFinite) ? item.toDouble() : 0.0,
    ];
    final meanLuma = ((raw['meanLuma'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
    final inferenceMs = (raw['inferenceMs'] as num?)?.toInt() ?? 0;
    final summary = summarizeDisparityGrid(grid, width: width, height: height);
    final dropoff = analyzeDropoff(grid, width: width, height: height);

    return DepthEstimationResult(
      width: width,
      height: height,
      disparityGrid: grid,
      zoneSummary: summary,
      meanLuma: meanLuma,
      inferenceMs: inferenceMs,
      dropoff: dropoff,
    );
  }

  @override
  Future<void> dispose() async {
    if (!_initialized) return;
    _initialized = false;
    try {
      await _channel.invokeMethod<bool>('dispose');
    } catch (_) {
      // Best-effort native cleanup.
    }
  }
}
