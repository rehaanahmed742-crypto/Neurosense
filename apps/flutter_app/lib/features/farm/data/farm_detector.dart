import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../biosense/data/biosense_vision_service.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import '../../biosense/domain/detection_filter.dart';
import '../../mindpicture/data/object_detection.dart';
import '../domain/farm_models.dart';

/// Minimal detector abstraction used by the farm screens so tests can inject
/// a fake without touching MediaPipe or the filesystem.
abstract class FarmDetector {
  Future<DetectionResult> detectFile(String imagePath);
  Future<void> dispose();
}

class MediaPipeFarmDetector implements FarmDetector {
  MediaPipeFarmDetector({BioSenseLiveDetector? detector})
      : _detector = detector ?? MediaPipeBioSenseLiveDetector();

  final BioSenseLiveDetector _detector;
  bool _initialized = false;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await _detector.initialize(runningMode: RunningMode.image);
    _initialized = true;
  }

  @override
  Future<DetectionResult> detectFile(String imagePath) async {
    await _ensureInitialized();
    return _detector.detectFile(imagePath);
  }

  @override
  Future<void> dispose() async {
    await _detector.dispose();
  }
}

/// Coarse luma/edge evidence from a still image. Returns null when the image
/// cannot be decoded (treat as uncertain).
Future<FarmFrameQuality?> assessFarmFrameQuality(String imagePath) async {
  try {
    final bytes = await (File(imagePath).readAsBytes());
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 128);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    codec.dispose();
    if (byteData == null) return null;

    final width = image.width;
    final height = image.height;
    final pixels = byteData.buffer.asUint8List();
    // Mean luma.
    double lumaSum = 0.0;
    int count = 0;
    final luma = List<double>.filled(width * height, 0.0);
    for (var i = 0; i < width * height; i++) {
      final r = pixels[i * 4];
      final g = pixels[i * 4 + 1];
      final b = pixels[i * 4 + 2];
      final y = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
      luma[i] = y;
      lumaSum += y;
      count++;
    }
    final meanLuma = count == 0 ? 0.0 : lumaSum / count;

    // Mean absolute gradient (horizontal + vertical), normalised.
    double gradSum = 0.0;
    int gradCount = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final idx = y * width + x;
        final right = x + 1 < width ? luma[idx + 1] : luma[idx];
        final down = y + 1 < height ? luma[idx + width] : luma[idx];
        gradSum += (right - luma[idx]).abs() + (down - luma[idx]).abs();
        gradCount++;
      }
    }
    final edgeEnergy =
        gradCount == 0 ? 0.0 : (gradSum / gradCount) / 2.0;
    return FarmFrameQuality(meanLuma: meanLuma, edgeEnergy: edgeEnergy);
  } catch (error, stack) {
    debugPrint('assessFarmFrameQuality failed: $error\n$stack');
    return null;
  }
}
