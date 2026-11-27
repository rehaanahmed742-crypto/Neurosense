import 'dart:async';

import 'package:sensors_plus/sensors_plus.dart';

/// Detects a deliberate shake from accelerometer deltas with a cooldown.
/// Injectable stream keeps this testable without device sensors.
class ShakeDetector {
  ShakeDetector(
    Stream<AccelerometerEvent> events, {
    this.threshold = 18.0,
    this.cooldown = const Duration(seconds: 2),
  }) : _events = events;

  final Stream<AccelerometerEvent> _events;
  final double threshold;
  final Duration cooldown;

  StreamSubscription<AccelerometerEvent>? _subscription;
  DateTime _lastShake = DateTime.fromMillisecondsSinceEpoch(0);
  AccelerometerEvent? _previous;

  void start(void Function() onShake) {
    _subscription ??= _events.listen((event) {
      final previous = _previous;
      _previous = event;
      if (previous == null) return;
      final delta = (event.x - previous.x).abs() +
          (event.y - previous.y).abs() +
          (event.z - previous.z).abs();
      if (delta < threshold) return;
      final now = DateTime.now();
      if (now.difference(_lastShake) < cooldown) return;
      _lastShake = now;
      onShake();
    });
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
    _previous = null;
  }
}
