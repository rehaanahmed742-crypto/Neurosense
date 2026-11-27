import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'package:neurosense_x/core/sensors/shake_detector.dart';

UserAccelerometerEvent userAccel(double x, double y, double z, DateTime time) =>
    UserAccelerometerEvent(x, y, z, time);

AccelerometerEvent rawAccel(double x, double y, double z, DateTime time) =>
    AccelerometerEvent(x, y, z, time);

void main() {
  test('deliberate multi-reversal shake fires once and ignores single spikes', () async {
    final controller = StreamController<UserAccelerometerEvent>.broadcast();
    var shakes = 0;
    final detector = ShakeDetector.userAccelerometer(
      controller.stream,
      threshold: 13.5,
      requiredReversals: 3,
      window: const Duration(milliseconds: 700),
      cooldown: const Duration(milliseconds: 500),
    );
    detector.start(() => shakes++);

    final t0 = DateTime(2026, 11, 27, 12, 0, 0);
    // Calm stream does not trigger.
    controller.add(userAccel(0.2, 0.1, 0.0, t0));
    controller.add(userAccel(1.1, -0.5, 0.4, t0.add(const Duration(milliseconds: 50))));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 0);

    // Single isolated bump does not trigger.
    controller.add(userAccel(16.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 100))));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 0);

    // Three directional reversals inside window trigger once.
    controller.add(userAccel(-16.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 200))));
    controller.add(userAccel(16.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 300))));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 1);

    // Further oscillation inside cooldown is suppressed.
    controller.add(userAccel(-17.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 350))));
    controller.add(userAccel(17.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 400))));
    controller.add(userAccel(-17.0, 0.0, 0.0, t0.add(const Duration(milliseconds: 450))));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 1, reason: 'cooldown must suppress repeated shakes');

    detector.stop();
    await controller.close();
  });

  test('raw accelerometer adapter filters gravity tilts and handles stream errors', () async {
    final controller = StreamController<AccelerometerEvent>.broadcast();
    var shakes = 0;
    final detector = ShakeDetector.accelerometer(
      controller.stream,
      threshold: 13.5,
      requiredReversals: 3,
    );
    detector.start(() => shakes++);

    final t0 = DateTime(2026, 11, 27, 12, 0, 0);
    // Normal phone pickup / tilt with gravity ~9.81 m/s^2 stays quiet.
    controller.add(rawAccel(0.0, 9.81, 0.0, t0));
    controller.add(rawAccel(5.0, 8.4, 0.0, t0.add(const Duration(milliseconds: 80))));
    controller.add(rawAccel(9.81, 0.0, 0.0, t0.add(const Duration(milliseconds: 160))));
    controller.addError(StateError('sensor unavailable'));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 0);

    detector.stop();
    await controller.close();
  });
}
