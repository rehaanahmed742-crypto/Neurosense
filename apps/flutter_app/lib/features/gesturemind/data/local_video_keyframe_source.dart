import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ordered JPEG keyframes decoded from a local video file.
@immutable
class LocalVideoKeyframes {
  const LocalVideoKeyframes({
    required this.timestampsMs,
    required this.jpegFrames,
  });

  final List<int> timestampsMs;
  final List<Uint8List> jpegFrames;

  bool get isEmpty => jpegFrames.isEmpty;
}

/// Platform boundary for local video decoding. Never uploads the raw video.
abstract class LocalVideoKeyframeSource {
  Future<LocalVideoKeyframes> extract(
    String path, {
    double fps = 5,
    int maxDimension = 512,
  });
}

/// Android `MediaMetadataRetriever` implementation using a platform channel.
class PlatformVideoKeyframeSource implements LocalVideoKeyframeSource {
  const PlatformVideoKeyframeSource({this.channel = const MethodChannel(_channelName)});

  static const _channelName = 'com.neurosense.neurosense_x/video_keyframes';
  final MethodChannel channel;

  @override
  Future<LocalVideoKeyframes> extract(
    String path, {
    double fps = 5,
    int maxDimension = 512,
  }) async {
    final result = await channel.invokeMapMethod<String, dynamic>('extract', {
      'path': path,
      'fps': fps,
      'maxDimension': maxDimension,
    });
    if (result == null) {
      throw PlatformException(
        code: 'no_keyframes',
        message: 'No keyframes were decoded from this video.',
      );
    }
    final frames = (result['frames_b64'] as List<dynamic>? ?? const [])
        .map((value) => base64Decode(value as String))
        .toList(growable: false);
    final timestamps = (result['timestamps_ms'] as List<dynamic>? ?? const [])
        .map((value) => (value as num).toInt())
        .toList(growable: false);
    if (frames.length != timestamps.length) {
      throw PlatformException(
        code: 'invalid_keyframes',
        message: 'Keyframe timestamps and images are inconsistent.',
      );
    }
    return LocalVideoKeyframes(
      timestampsMs: timestamps,
      jpegFrames: frames,
    );
  }
}
