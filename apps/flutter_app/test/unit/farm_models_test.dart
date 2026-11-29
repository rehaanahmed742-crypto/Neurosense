import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';

DetectedObject _obj(String label, double score, {int left = 10, int top = 10, int right = 100, int bottom = 100}) {
  return DetectedObject(label: label, score: score, left: left, top: top, right: right, bottom: bottom);
}

void main() {
  group('countFarmObjects', () {
    test('maps supported COCO classes to farm classes', () {
      final result = countFarmObjects(
        objects: [
          _obj('sheep', 0.9),
          _obj('cow', 0.8),
          _obj('bird', 0.7),
          _obj('person', 0.95),
        ],
        imageWidth: 200,
        imageHeight: 200,
        quality: const FarmFrameQuality(meanLuma: 0.5, edgeEnergy: 0.1),
      );
      expect(result.isUncertain, isFalse);
      expect(result.counts.sheep, 1);
      expect(result.counts.cows, 1);
      expect(result.counts.hens, 1);
      expect(result.counts.people, 1);
      expect(result.detections.any((d) => d.isProxy), isTrue);
    });

    test('ignores non-farm classes', () {
      final result = countFarmObjects(
        objects: [_obj('dog', 0.9), _obj('car', 0.9)],
        imageWidth: 200,
        imageHeight: 200,
        quality: const FarmFrameQuality(meanLuma: 0.5, edgeEnergy: 0.1),
      );
      expect(result.counts.total, 0);
      expect(result.isUncertain, isTrue);
    });

    test('dark frame is uncertain', () {
      final result = countFarmObjects(
        objects: [_obj('sheep', 0.9)],
        imageWidth: 200,
        imageHeight: 200,
        quality: const FarmFrameQuality(meanLuma: 0.05, edgeEnergy: 0.1),
      );
      expect(result.isUncertain, isTrue);
      expect(result.uncertainReason, contains('dark'));
    });

    test('blurry frame is uncertain', () {
      final result = countFarmObjects(
        objects: [_obj('sheep', 0.9)],
        imageWidth: 200,
        imageHeight: 200,
        quality: const FarmFrameQuality(meanLuma: 0.5, edgeEnergy: 0.001),
      );
      expect(result.isUncertain, isTrue);
      expect(result.uncertainReason, contains('blurry'));
    });

    test('no quality is uncertain', () {
      final result = countFarmObjects(
        objects: [_obj('sheep', 0.9)],
        imageWidth: 200,
        imageHeight: 200,
      );
      expect(result.isUncertain, isTrue);
    });

    test('no detections is uncertain', () {
      final result = countFarmObjects(
        objects: const [],
        imageWidth: 200,
        imageHeight: 200,
        quality: const FarmFrameQuality(meanLuma: 0.5, edgeEnergy: 0.1),
      );
      expect(result.isUncertain, isTrue);
    });

    test('manual adjustment clamps at zero', () {
      final c = const FarmCounts(sheep: 1).adjusted(FarmClass.sheep, -5);
      expect(c.sheep, 0);
    });
  });

  group('FarmExpectedRange', () {
    test('isLow/isHigh', () {
      const r = FarmExpectedRange(min: 5, max: 10);
      expect(r.isLow(3), isTrue);
      expect(r.isHigh(12), isTrue);
      expect(r.isLow(7), isFalse);
    });

    test('fromJson rejects invalid', () {
      expect(FarmExpectedRange.fromJson({'min': 10, 'max': 5}), isNull);
      expect(FarmExpectedRange.fromJson('bad'), isNull);
    });
  });

  group('evaluateFarmAlerts', () {
    test('produces low alert', () {
      final alerts = evaluateFarmAlerts(
        counts: const FarmCounts(hens: 2),
        ranges: {FarmClass.hens: const FarmExpectedRange(min: 5, max: 10)},
      );
      expect(alerts.length, 1);
      expect(alerts.first.direction, FarmAlertDirection.low);
      expect(alerts.first.headline, 'Hens low today');
    });

    test('produces high alert', () {
      final alerts = evaluateFarmAlerts(
        counts: const FarmCounts(cows: 20),
        ranges: {FarmClass.cows: const FarmExpectedRange(min: 5, max: 10)},
      );
      expect(alerts.length, 1);
      expect(alerts.first.direction, FarmAlertDirection.high);
    });

    test('no alert when in range', () {
      final alerts = evaluateFarmAlerts(
        counts: const FarmCounts(sheep: 7),
        ranges: {FarmClass.sheep: const FarmExpectedRange(min: 5, max: 10)},
      );
      expect(alerts, isEmpty);
    });
  });
}
