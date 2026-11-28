import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/accessibility/feedback.dart';

/// Platform abstraction for SafePath 2.0 hardware vibration and audible tones.
abstract class ObstacleAlertService {
  Future<void> vibrate(String urgency);
  Future<void> playTone(String urgency);
  Future<void> dispose();
}

/// MethodChannel client backed by Android `ObstacleAlertChannel`.
class MethodChannelObstacleAlertService implements ObstacleAlertService {
  MethodChannelObstacleAlertService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.neurosense.neurosense_x/obstacle_alert';

  final MethodChannel _channel;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> vibrate(String urgency) async {
    if (!_isAndroid) {
      AppFeedback.medium();
      return;
    }
    try {
      await _channel.invokeMethod<bool>(
        'vibrate',
        <String, Object?>{'intensity': urgency},
      );
    } catch (_) {
      AppFeedback.medium();
    }
  }

  @override
  Future<void> playTone(String urgency) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>(
        'playTone',
        <String, Object?>{'urgency': urgency},
      );
    } catch (_) {
      // Audible tone is best-effort; never fail depth scans on audio errors.
    }
  }

  @override
  Future<void> dispose() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('dispose');
    } catch (_) {
      // Best-effort native cleanup.
    }
  }
}
