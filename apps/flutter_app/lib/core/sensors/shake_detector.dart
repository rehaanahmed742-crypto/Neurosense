import 'dart:async';
import 'dart:math' as math;

import 'package:sensors_plus/sensors_plus.dart';

/// Gravity-subtracted acceleration sample for deliberate shake detection.
class ShakeSample {
  const ShakeSample(this.x, this.y, this.z, this.timestamp);

  final double x;
  final double y;
  final double z;
  final DateTime timestamp;
}

/// Detects a deliberate multi-reversal shake within a short sliding window.
/// Single tilts or gentle pickups do not trigger navigation.
class ShakeDetector {
  ShakeDetector(
    Stream<ShakeSample> samples, {
    this.threshold = 13.5,
    this.requiredReversals = 3,
    this.window = const Duration(milliseconds: 700),
    this.cooldown = const Duration(milliseconds: 2500),
  }) : _samples = samples;

  factory ShakeDetector.userAccelerometer(
    Stream<UserAccelerometerEvent> events, {
    double threshold = 13.5,
    int requiredReversals = 3,
    Duration window = const Duration(milliseconds: 700),
    Duration cooldown = const Duration(milliseconds: 2500),
  }) {
    return ShakeDetector(
      events.map((e) => ShakeSample(e.x, e.y, e.z, e.timestamp)),
      threshold: threshold,
      requiredReversals: requiredReversals,
      window: window,
      cooldown: cooldown,
    );
  }

  /// Fallback when only raw gravity-inclusive accelerometer samples exist:
  /// estimates gravity with an exponential low-pass filter before measuring bursts.
  factory ShakeDetector.accelerometer(
    Stream<AccelerometerEvent> events, {
    double threshold = 13.5,
    int requiredReversals = 3,
    Duration window = const Duration(milliseconds: 700),
    Duration cooldown = const Duration(milliseconds: 2500),
  }) {
    var gx = 0.0;
    var gy = 0.0;
    var gz = 0.0;
    var initialized = false;
    const alpha = 0.8;
    return ShakeDetector(
      events.map((e) {
        if (!initialized) {
          gx = e.x;
          gy = e.y;
          gz = e.z;
          initialized = true;
        } else {
          gx = alpha * gx + (1 - alpha) * e.x;
          gy = alpha * gy + (1 - alpha) * e.y;
          gz = alpha * gz + (1 - alpha) * e.z;
        }
        return ShakeSample(e.x - gx, e.y - gy, e.z - gz, e.timestamp);
      }),
      threshold: threshold,
      requiredReversals: requiredReversals,
      window: window,
      cooldown: cooldown,
    );
  }

  final Stream<ShakeSample> _samples;
  final double threshold;
  final int requiredReversals;
  final Duration window;
  final Duration cooldown;

  StreamSubscription<ShakeSample>? _subscription;
  DateTime _lastShake = DateTime.fromMillisecondsSinceEpoch(0);
  final List<_BurstPeak> _peaks = [];

  void start(void Function() onShake) {
    _subscription ??= _samples.listen(
      (sample) {
        final magnitude = math.sqrt(
          sample.x * sample.x + sample.y * sample.y + sample.z * sample.z,
        );
        if (magnitude < threshold) return;

        final now = sample.timestamp;
        if (now.difference(_lastShake) < cooldown) return;

        final dominant = _dominantSigned(sample.x, sample.y, sample.z);
        _peaks.removeWhere((p) => now.difference(p.time) > window);

        // Count consecutive peaks whose dominant direction reverses or differs sharply.
        if (_peaks.isEmpty || _peaks.last.sign != dominant.sign) {
          _peaks.add(_BurstPeak(now, dominant.sign));
        }

        if (_peaks.length >= requiredReversals) {
          _peaks.clear();
          _lastShake = now;
          onShake();
        }
      },
      onError: (_) {
        // Sensor unavailable or paused — fail silently without crashing UI.
      },
    );
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
    _peaks.clear();
  }

  static ({int sign}) _dominantSigned(double x, double y, double z) {
    final ax = x.abs();
    final ay = y.abs();
    final az = z.abs();
    if (ax >= ay && ax >= az) {
      return (sign: x >= 0 ? 1 : -1);
    }
    if (ay >= ax && ay >= az) {
      return (sign: y >= 0 ? 2 : -2);
    }
    return (sign: z >= 0 ? 3 : -3);
  }
}

class _BurstPeak {
  const _BurstPeak(this.time, this.sign);
  final DateTime time;
  final int sign;
}
