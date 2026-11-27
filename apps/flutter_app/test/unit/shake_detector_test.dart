import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'package:neurosense_x/core/sensors/shake_detector.dart';

AccelerometerEvent event(double x, double y, double z) =>
    AccelerometerEvent(x, y, z, DateTime.now());

void main() {
  test('a deliberate shake fires once, a calm stream does not', () async {
    final controller = StreamController<AccelerometerEvent>.broadcast();
    var shakes = 0;
    final detector = ShakeDetector(
      controller.stream,
      threshold: 18,
      cooldown: const Duration(milliseconds: 200),
    );
    detector.start(() => shakes++);

    controller.add(event(0, 0, 0));
    controller.add(event(0.1, 0.1, 0.1));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 0);

    controller.add(event(20, -20, 20));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 1);

    controller.add(event(20, -20, 20));
    await Future<void>.delayed(Duration.zero);
    expect(shakes, 1, reason: 'cooldown must suppress repeated shakes');

    detector.stop();
    await controller.close();
  });
}
