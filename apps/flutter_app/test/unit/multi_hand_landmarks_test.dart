import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'package:neurosense_x/features/gesturemind/domain/multi_hand_landmarks.dart';
import 'package:neurosense_x/features/gesturemind/domain/temporal_landmark_buffer.dart';
import 'package:neurosense_x/features/gesturemind/presentation/preview_transform.dart';

List<Offset> makeHandPoints({
  double offsetX = 0.2,
  double offsetY = 0.3,
  double stepX = 0.01,
  double stepY = 0.015,
}) {
  return [
    for (var i = 0; i < 21; i++)
      Offset(offsetX + i * stepX, offsetY + i * stepY),
  ];
}

List<NormalizedLandmark> makeMediaPipeLandmarks(List<Offset> points) {
  return [
    for (final p in points) NormalizedLandmark(x: p.dx, y: p.dy, z: 0.0),
  ];
}

double dist(Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  return math.sqrt(dx * dx + dy * dy);
}

void main() {
  const extractor = BimanualFeatureExtractor();

  group('BimanualFeatureExtractor', () {
    test('exposes schema metadata and exact feature dimension 93', () {
      expect(BimanualFeatureExtractor.schemaVersion, 'isl-bimanual-static-v1');
      expect(BimanualFeatureExtractor.featureDim, 93);
    });

    test('handles missing hands with a 93-float zero vector', () {
      final result = extractor.extract(const []);
      expect(result, isNotNull);
      expect(result!.features.length, 93);
      expect(result.leftPresent, isFalse);
      expect(result.rightPresent, isFalse);
      expect(result.bothPresent, isFalse);
      expect(result.hasAnyHand, isFalse);
      expect(result.leftPoints, isNull);
      expect(result.rightPoints, isNull);
      expect(result.features.every((v) => v == 0.0), isTrue);
    });

    test('extracts single left hand accurately', () {
      final points = makeHandPoints(offsetX: 0.15, offsetY: 0.25);
      final result = extractor.extract([
        HandObservation(handedness: HandednessSlot.left, points: points),
      ])!;

      expect(result.features.length, 93);
      expect(result.leftPresent, isTrue);
      expect(result.rightPresent, isFalse);
      expect(result.bothPresent, isFalse);
      expect(result.hasAnyHand, isTrue);
      expect(result.leftPoints, equals(points));
      expect(result.rightPoints, isNull);

      for (var i = 0; i < 21; i++) {
        expect(result.features[i * 2], closeTo(points[i].dx, 1e-9));
        expect(result.features[i * 2 + 1], closeTo(points[i].dy, 1e-9));
      }
      for (var i = 42; i < 84; i++) {
        expect(result.features[i], 0.0);
      }
      expect(result.features[84], 1.0);
      expect(result.features[85], 0.0);
      expect(result.features.sublist(86, 89), [0.0, 0.0, 0.0]);
      expect(result.features[89], closeTo(dist(points[0], points[9]), 1e-9));
      expect(result.features[90], 0.0);
      expect(result.features[91], closeTo(dist(points[4], points[8]), 1e-9));
      expect(result.features[92], 0.0);
    });

    test('extracts single right hand accurately', () {
      final points = makeHandPoints(offsetX: 0.65, offsetY: 0.2);
      final result = extractor.extract([
        HandObservation(handedness: HandednessSlot.right, points: points),
      ])!;

      expect(result.features.length, 93);
      expect(result.leftPresent, isFalse);
      expect(result.rightPresent, isTrue);
      expect(result.bothPresent, isFalse);
      expect(result.leftPoints, isNull);
      expect(result.rightPoints, equals(points));

      for (var i = 0; i < 42; i++) {
        expect(result.features[i], 0.0);
      }
      for (var i = 0; i < 21; i++) {
        expect(result.features[42 + i * 2], closeTo(points[i].dx, 1e-9));
        expect(result.features[42 + i * 2 + 1], closeTo(points[i].dy, 1e-9));
      }
      expect(result.features[84], 0.0);
      expect(result.features[85], 1.0);
      expect(result.features.sublist(86, 89), [0.0, 0.0, 0.0]);
      expect(result.features[89], 0.0);
      expect(result.features[90], closeTo(dist(points[0], points[9]), 1e-9));
      expect(result.features[91], 0.0);
      expect(result.features[92], closeTo(dist(points[4], points[8]), 1e-9));
    });

    test('extracts two hands canonically regardless of input order', () {
      final leftPts = makeHandPoints(offsetX: 0.2, offsetY: 0.4);
      final rightPts =
          makeHandPoints(offsetX: 0.7, offsetY: 0.1, stepX: 0.008, stepY: 0.01);

      final lr = extractor.extract([
        HandObservation(handedness: HandednessSlot.left, points: leftPts),
        HandObservation(handedness: HandednessSlot.right, points: rightPts),
      ])!;
      final rl = extractor.extract([
        HandObservation(handedness: HandednessSlot.right, points: rightPts),
        HandObservation(handedness: HandednessSlot.left, points: leftPts),
      ])!;

      expect(lr.bothPresent, isTrue);
      expect(lr.features, equals(rl.features));

      final dx = rightPts[0].dx - leftPts[0].dx;
      final dy = rightPts[0].dy - leftPts[0].dy;
      expect(lr.features[84], 1.0);
      expect(lr.features[85], 1.0);
      expect(lr.features[86], closeTo(dx, 1e-9));
      expect(lr.features[87], closeTo(dy, 1e-9));
      expect(lr.features[88], closeTo(math.sqrt(dx * dx + dy * dy), 1e-9));
      expect(lr.features[89], closeTo(dist(leftPts[0], leftPts[9]), 1e-9));
      expect(lr.features[90], closeTo(dist(rightPts[0], rightPts[9]), 1e-9));
      expect(lr.features[91], closeTo(dist(leftPts[4], leftPts[8]), 1e-9));
      expect(lr.features[92], closeTo(dist(rightPts[4], rightPts[8]), 1e-9));
    });

    test('preserves explicit left/right slots even when hands cross', () {
      final crossedLeft = makeHandPoints(offsetX: 0.8, offsetY: 0.5);
      final crossedRight = makeHandPoints(offsetX: 0.15, offsetY: 0.5);

      final result = extractor.extract([
        HandObservation(handedness: HandednessSlot.left, points: crossedLeft),
        HandObservation(handedness: HandednessSlot.right, points: crossedRight),
      ])!;

      expect(result.leftPoints, equals(crossedLeft));
      expect(result.rightPoints, equals(crossedRight));
      expect(result.features[86], closeTo(0.15 - 0.8, 1e-9));
    });

    test('resolves unknown handedness and same-label collisions deterministically',
        () {
      final smallerX = makeHandPoints(offsetX: 0.2, offsetY: 0.3);
      final largerX = makeHandPoints(offsetX: 0.7, offsetY: 0.3);

      // Two unknown hands -> ordered by rotated wrist x.
      final bothUnknown = extractor.extract([
        HandObservation(handedness: HandednessSlot.unknown, points: largerX),
        HandObservation(handedness: HandednessSlot.unknown, points: smallerX),
      ])!;
      expect(bothUnknown.leftPoints, equals(smallerX));
      expect(bothUnknown.rightPoints, equals(largerX));

      // Same-label collision -> ordered by rotated wrist x.
      final doubleLeft = extractor.extract([
        HandObservation(handedness: HandednessSlot.left, points: largerX),
        HandObservation(handedness: HandednessSlot.left, points: smallerX),
      ])!;
      expect(doubleLeft.leftPoints, equals(smallerX));
      expect(doubleLeft.rightPoints, equals(largerX));

      // Occupied explicit slot is never overwritten by an unknown hand.
      final leftPlusUnknown = extractor.extract([
        HandObservation(handedness: HandednessSlot.left, points: largerX),
        HandObservation(handedness: HandednessSlot.unknown, points: smallerX),
      ])!;
      expect(leftPlusUnknown.leftPoints, equals(largerX));
      expect(leftPlusUnknown.rightPoints, equals(smallerX));

      final rightPlusUnknown = extractor.extract([
        HandObservation(handedness: HandednessSlot.right, points: smallerX),
        HandObservation(handedness: HandednessSlot.unknown, points: largerX),
      ])!;
      expect(rightPlusUnknown.leftPoints, equals(largerX));
      expect(rightPlusUnknown.rightPoints, equals(smallerX));
    });

    test('ties in wrist x are broken by wrist y, matching Python training parity',
        () {
      final upper = makeHandPoints(offsetX: 0.4, offsetY: 0.2);
      final lower = makeHandPoints(offsetX: 0.4, offsetY: 0.7);
      final result = extractor.extract([
        HandObservation(handedness: HandednessSlot.unknown, points: lower),
        HandObservation(handedness: HandednessSlot.unknown, points: upper),
      ])!;
      expect(result.leftPoints, equals(upper));
      expect(result.rightPoints, equals(lower));
    });

    test('rotates coordinates without mirroring for 0, 90, 180, 270 degrees',
        () {
      final leftPts = makeHandPoints(offsetX: 0.2, offsetY: 0.35);
      final rightPts = makeHandPoints(offsetX: 0.6, offsetY: 0.25);

      for (final rotation in [0, 90, 180, 270]) {
        final result = extractor.extract(
          [
            HandObservation(handedness: HandednessSlot.left, points: leftPts),
            HandObservation(
              handedness: HandednessSlot.right,
              points: rightPts,
            ),
          ],
          rotationDegrees: rotation,
        )!;

        for (var i = 0; i < 21; i++) {
          final (elx, ely) = rotateNormalizedPoint(
            leftPts[i].dx,
            leftPts[i].dy,
            rotation,
            mirror: false,
          );
          final (erx, ery) = rotateNormalizedPoint(
            rightPts[i].dx,
            rightPts[i].dy,
            rotation,
            mirror: false,
          );
          expect(result.features[i * 2], closeTo(elx, 1e-9));
          expect(result.features[i * 2 + 1], closeTo(ely, 1e-9));
          expect(result.features[42 + i * 2], closeTo(erx, 1e-9));
          expect(result.features[42 + i * 2 + 1], closeTo(ery, 1e-9));
        }

        if (rotation == 90) {
          // Verify explicitly that mirror: false is enforced (90deg: (1-y, x)).
          expect(result.features[0], closeTo(1.0 - leftPts[0].dy, 1e-9));
          expect(result.features[1], closeTo(leftPts[0].dx, 1e-9));
        }
      }
    });

    test('orders unknown hands using rotated wrist x', () {
      // Raw: A has smaller x (0.1, 0.8), B has larger x (0.9, 0.2).
      // At 90 deg clockwise (1 - y, x): A becomes (0.2, 0.1), B becomes (0.8, 0.9).
      // At 270 deg clockwise (y, 1 - x): A becomes (0.8, 0.9), B becomes (0.2, 0.1).
      final handA = makeHandPoints(offsetX: 0.1, offsetY: 0.8, stepX: 0, stepY: 0);
      final handB = makeHandPoints(offsetX: 0.9, offsetY: 0.2, stepX: 0, stepY: 0);

      final rot270 = extractor.extract(
        [
          HandObservation(handedness: HandednessSlot.unknown, points: handA),
          HandObservation(handedness: HandednessSlot.unknown, points: handB),
        ],
        rotationDegrees: 270,
      )!;
      expect(rot270.leftPoints![0].dx, closeTo(0.2, 1e-9));
      expect(rot270.rightPoints![0].dx, closeTo(0.8, 1e-9));
    });

    test('rejects invalid landmark counts and non-finite coordinates', () {
      final shortHand = makeHandPoints().sublist(0, 20);
      expect(
        extractor.extract([
          HandObservation(handedness: HandednessSlot.left, points: shortHand),
        ]),
        isNull,
      );

      final longHand = [...makeHandPoints(), const Offset(0.5, 0.5)];
      expect(
        extractor.extract([
          HandObservation(handedness: HandednessSlot.left, points: longHand),
        ]),
        isNull,
      );

      final nanHand = makeHandPoints();
      nanHand[5] = const Offset(double.nan, 0.4);
      expect(
        extractor.extract([
          HandObservation(handedness: HandednessSlot.left, points: nanHand),
        ]),
        isNull,
      );

      final infHand = makeHandPoints();
      infHand[12] = const Offset(0.4, double.infinity);
      expect(
        extractor.extract([
          HandObservation(handedness: HandednessSlot.right, points: infHand),
        ]),
        isNull,
      );

      // Valid + invalid in the same frame returns null rather than dropping half.
      expect(
        extractor.extract([
          HandObservation(
            handedness: HandednessSlot.left,
            points: makeHandPoints(),
          ),
          HandObservation(handedness: HandednessSlot.right, points: nanHand),
        ]),
        isNull,
      );
    });

    test('builds HandObservation cleanly from MediaPipe types', () {
      final leftPts = makeHandPoints(offsetX: 0.2, offsetY: 0.3);
      final rightPts = makeHandPoints(offsetX: 0.7, offsetY: 0.3);
      final mpResult = HandLandmarkerResult(
        handedness: const [
          [MediaPipeCategory(index: 0, score: 0.98, categoryName: 'Right')],
          [MediaPipeCategory(index: 1, score: 0.95, categoryName: 'left')],
        ],
        handLandmarks: [
          makeMediaPipeLandmarks(rightPts),
          makeMediaPipeLandmarks(leftPts),
        ],
        handWorldLandmarks: const [[], []],
        imageWidth: 640,
        imageHeight: 480,
        timestampMilliseconds: 42,
      );

      final extracted = extractor.extractFromResult(mpResult)!;
      expect(extracted.bothPresent, isTrue);
      expect(extracted.leftPoints, equals(leftPts));
      expect(extracted.rightPoints, equals(rightPts));
    });

    test('matches shared isl_landmark_parity.json fixture if present', () {
      final candidatePaths = [
        'test/fixtures/isl_landmark_parity.json',
        '../../tests/fixtures/isl_landmark_parity.json',
      ];
      File? fixtureFile;
      for (final path in candidatePaths) {
        final file = File(path);
        if (file.existsSync()) {
          fixtureFile = file;
          break;
        }
      }
      if (fixtureFile == null) {
        return;
      }

      final payload =
          jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
      final cases = payload['frame_cases'] as List<dynamic>? ?? const [];
      expect(cases, isNotEmpty);
      for (final rawCase in cases) {
        final c = rawCase as Map<String, dynamic>;
        final rotation = (c['rotation_degrees'] as num?)?.toInt() ?? 0;
        final rawHands = c['hands'] as List<dynamic>;
        final observations = <HandObservation>[
          for (final h in rawHands)
            HandObservation(
              handedness: HandObservation.parseHandedness(
                (h as Map<String, dynamic>)['handedness'] as String?,
              ),
              points: [
                for (final pt in (h['landmarks'] as List<dynamic>))
                  Offset(
                    ((pt as List<dynamic>)[0] as num).toDouble(),
                    (pt[1] as num).toDouble(),
                  ),
              ],
            ),
        ];
        final expected = (c['expected_features'] as List<dynamic>)
            .map((v) => (v as num).toDouble())
            .toList();

        final actual = extractor.extract(
          observations,
          rotationDegrees: rotation,
        );
        expect(actual, isNotNull, reason: 'case ${c['name']}');
        expect(actual!.features.length, 93);
        for (var i = 0; i < 93; i++) {
          expect(
            (actual.features[i] - expected[i]).abs(),
            lessThanOrEqualTo(1e-6),
            reason: 'case ${c['name']} feature $i',
          );
        }
      }
    });
  });

  group('TemporalLandmarkBuffer', () {
    List<double> filledFrame(double value) => List<double>.filled(93, value);

    test('left-pads with zero frames and 0.0 mask when below maxFrames', () {
      final buffer = TemporalLandmarkBuffer();
      expect(buffer.length, 0);
      expect(buffer.hasValidWindow, isFalse);
      expect(buffer.isCancelled, isFalse);

      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: 100,
          hasHands: true,
        ),
        isTrue,
      );
      expect(
        buffer.push(
          features: filledFrame(0.0),
          timestampMs: 133,
          hasHands: false,
        ),
        isTrue,
      );
      expect(
        buffer.push(
          features: filledFrame(2.0),
          timestampMs: 166,
          hasHands: true,
        ),
        isTrue,
      );

      expect(buffer.length, 3);
      expect(buffer.hasValidWindow, isTrue);

      final seq = buffer.sequence();
      expect(seq.length, 30);
      expect(seq.frames.length, 30);
      expect(seq.mask.length, 30);
      expect(seq.validFrameCount, 2);

      for (var i = 0; i < 27; i++) {
        expect(seq.mask[i], 0.0);
        expect(seq.frames[i].every((v) => v == 0.0), isTrue);
      }
      expect(seq.mask[27], 1.0);
      expect(seq.frames[27].first, 1.0);
      expect(seq.mask[28], 0.0);
      expect(seq.frames[28].first, 0.0);
      expect(seq.mask[29], 1.0);
      expect(seq.frames[29].first, 2.0);
    });

    test('keeps tail maxFrames when pushed more than maxFrames', () {
      final buffer = TemporalLandmarkBuffer();
      for (var i = 0; i < 35; i++) {
        final ok = buffer.push(
          features: filledFrame(i.toDouble()),
          timestampMs: i * 33,
          hasHands: true,
        );
        expect(ok, isTrue);
      }

      expect(buffer.length, 30);
      final seq = buffer.sequence();
      expect(seq.length, 30);
      expect(seq.validFrameCount, 30);
      expect(seq.frames.first.first, 5.0);
      expect(seq.frames.last.first, 34.0);
      expect(seq.flatten().length, 30 * 93);
    });

    test('rejects non-monotonic, negative, and stale timestamps', () {
      final buffer = TemporalLandmarkBuffer(maxStaleMs: 1000);

      // Negative timestamp rejected.
      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: -1,
          hasHands: true,
        ),
        isFalse,
      );

      // Stale frame relative to nowMs rejected.
      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: 500,
          hasHands: true,
          nowMs: 1501,
        ),
        isFalse,
      );
      expect(buffer.length, 0);

      // Exact boundary (nowMs - timestampMs == maxStaleMs) accepted.
      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: 500,
          hasHands: true,
          nowMs: 1500,
        ),
        isTrue,
      );

      // Equal or earlier timestamp rejected.
      expect(
        buffer.push(
          features: filledFrame(2.0),
          timestampMs: 500,
          hasHands: true,
        ),
        isFalse,
      );
      expect(
        buffer.push(
          features: filledFrame(2.0),
          timestampMs: 499,
          hasHands: true,
        ),
        isFalse,
      );
      expect(buffer.length, 1);
    });

    test('rejects wrong dimensions and non-finite feature values', () {
      final buffer = TemporalLandmarkBuffer();

      expect(
        buffer.push(
          features: List<double>.filled(92, 0.0),
          timestampMs: 10,
          hasHands: true,
        ),
        isFalse,
      );
      expect(
        buffer.push(
          features: List<double>.filled(94, 0.0),
          timestampMs: 10,
          hasHands: true,
        ),
        isFalse,
      );

      final nanFeatures = filledFrame(1.0);
      nanFeatures[10] = double.nan;
      expect(
        buffer.push(features: nanFeatures, timestampMs: 10, hasHands: true),
        isFalse,
      );

      final infFeatures = filledFrame(1.0);
      infFeatures[92] = double.negativeInfinity;
      expect(
        buffer.push(features: infFeatures, timestampMs: 10, hasHands: true),
        isFalse,
      );

      expect(buffer.length, 0);
    });

    test('copies pushed features defensively', () {
      final buffer = TemporalLandmarkBuffer();
      final mutable = filledFrame(3.0);
      expect(
        buffer.push(features: mutable, timestampMs: 10, hasHands: true),
        isTrue,
      );
      mutable[0] = 999.0;

      final seq = buffer.sequence();
      expect(seq.frames.last[0], 3.0);
    });

    test('tracks hasValidWindow across no-hand frames and reset', () {
      final buffer = TemporalLandmarkBuffer();
      expect(
        buffer.push(
          features: filledFrame(0.0),
          timestampMs: 10,
          hasHands: false,
        ),
        isTrue,
      );
      expect(buffer.hasValidWindow, isFalse);

      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: 20,
          hasHands: true,
        ),
        isTrue,
      );
      expect(buffer.hasValidWindow, isTrue);

      buffer.reset();
      expect(buffer.length, 0);
      expect(buffer.hasValidWindow, isFalse);
      expect(buffer.isCancelled, isFalse);

      // Timestamp monotonicity is cleared on reset.
      expect(
        buffer.push(
          features: filledFrame(2.0),
          timestampMs: 0,
          hasHands: true,
        ),
        isTrue,
      );
    });

    test('cancellation clears buffer and rejects subsequent pushes', () {
      final buffer = TemporalLandmarkBuffer();
      expect(
        buffer.push(
          features: filledFrame(1.0),
          timestampMs: 100,
          hasHands: true,
        ),
        isTrue,
      );

      buffer.cancel();
      expect(buffer.isCancelled, isTrue);
      expect(buffer.length, 0);
      expect(buffer.hasValidWindow, isFalse);
      expect(
        buffer.push(
          features: filledFrame(2.0),
          timestampMs: 200,
          hasHands: true,
        ),
        isFalse,
      );
      expect(buffer.length, 0);
    });
  });
}
