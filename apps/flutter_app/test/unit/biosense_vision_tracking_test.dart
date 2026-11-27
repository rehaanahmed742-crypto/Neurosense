import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:neurosense_x/features/biosense/data/biosense_vision_service.dart';
import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/biosense/domain/detection_filter.dart';
import 'package:neurosense_x/features/biosense/domain/multi_object_tracker.dart';
import 'package:neurosense_x/features/biosense/domain/pose_estimator.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';

DetectedObject _det(
  String label,
  double score,
  int left,
  int top,
  int right,
  int bottom,
) =>
    DetectedObject(
      label: label,
      score: score,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );

List<PoseLandmarkPoint> _blankLandmarks() => List.generate(
      33,
      (_) => const PoseLandmarkPoint(
        x: 0.0,
        y: 0.0,
        visibility: 0.0,
        presence: 0.0,
      ),
    );

DetectedPose _buildPose({
  required (double, double) shoulder,
  required (double, double) hip,
  required (double, double) knee,
  (double, double)? ankle,
  double visibility = 0.95,
}) {
  final pts = _blankLandmarks();
  pts[CoarsePostureClassifier.leftShoulderIndex] = PoseLandmarkPoint(
    x: shoulder.$1 - 0.03,
    y: shoulder.$2,
    visibility: visibility,
    presence: visibility,
  );
  pts[CoarsePostureClassifier.rightShoulderIndex] = PoseLandmarkPoint(
    x: shoulder.$1 + 0.03,
    y: shoulder.$2,
    visibility: visibility,
    presence: visibility,
  );
  pts[CoarsePostureClassifier.leftHipIndex] = PoseLandmarkPoint(
    x: hip.$1 - 0.03,
    y: hip.$2,
    visibility: visibility,
    presence: visibility,
  );
  pts[CoarsePostureClassifier.rightHipIndex] = PoseLandmarkPoint(
    x: hip.$1 + 0.03,
    y: hip.$2,
    visibility: visibility,
    presence: visibility,
  );
  pts[CoarsePostureClassifier.leftKneeIndex] = PoseLandmarkPoint(
    x: knee.$1 - 0.03,
    y: knee.$2,
    visibility: visibility,
    presence: visibility,
  );
  pts[CoarsePostureClassifier.rightKneeIndex] = PoseLandmarkPoint(
    x: knee.$1 + 0.03,
    y: knee.$2,
    visibility: visibility,
    presence: visibility,
  );
  if (ankle != null) {
    pts[CoarsePostureClassifier.leftAnkleIndex] = PoseLandmarkPoint(
      x: ankle.$1 - 0.03,
      y: ankle.$2,
      visibility: visibility,
      presence: visibility,
    );
    pts[CoarsePostureClassifier.rightAnkleIndex] = PoseLandmarkPoint(
      x: ankle.$1 + 0.03,
      y: ankle.$2,
      visibility: visibility,
      presence: visibility,
    );
  }
  return DetectedPose(landmarks: pts);
}

void main() {
  const imageW = 640;
  const imageH = 480;
  const filter = BioSenseDetectionFilter();
  final t0 = DateTime.utc(2026, 11, 27, 12, 0, 0);

  group('BioSenseDetectionFilter', () {
    test('accepts all 11 verified COCO living classes and rejects non-living/unsupported classes', () {
      final objects = <DetectedObject>[
        _det('Person', 0.85, 50, 50, 120, 200),
        for (var i = 0; i < BioSenseVisualCatalog.supportedAnimalClasses.length; i++)
          _det(
            BioSenseVisualCatalog.supportedAnimalClasses[i],
            0.75,
            130 + i * 35,
            60,
            160 + i * 35,
            150,
          ),
        _det('chair', 0.90, 20, 20, 80, 80),
        _det('car', 0.92, 100, 100, 200, 200),
        _det('fox', 0.88, 220, 220, 280, 290),
      ];

      final result = filter.filter(
        objects: objects,
        imageWidth: imageW,
        imageHeight: imageH,
      );

      expect(result.detections.length, 11);
      expect(result.ignoredUnsupportedCount, 3);
      expect(
        result.detections.where((d) => d.category == BioSenseCategory.person).length,
        1,
      );
      expect(
        result.detections.where((d) => d.category == BioSenseCategory.animal).length,
        10,
      );
    });

    test('enforces person and animal score thresholds, min box size, and clamps bounds', () {
      final result = filter.filter(
        objects: [
          _det('person', 0.44, 100, 100, 160, 220), // below 0.45
          _det('dog', 0.39, 100, 100, 160, 220), // below 0.40
          _det('person', 0.80, 100, 100, 106, 150), // width 6 < 8
          _det('cat', 0.70, -10, -5, 100, 120), // clamped inside [0..imageW, 0..imageH]
        ],
        imageWidth: imageW,
        imageHeight: imageH,
      );

      expect(result.detections.length, 1);
      final cat = result.detections.single;
      expect(cat.modelClass, 'cat');
      expect(cat.box.left, 0.0);
      expect(cat.box.top, 0.0);
      expect(cat.partialVisibility, isTrue);
    });

    test('suppresses same-class duplicates with NMS while keeping distinct classes', () {
      final result = filter.filter(
        objects: [
          _det('person', 0.90, 100, 100, 200, 300),
          _det('person', 0.72, 105, 105, 198, 295), // high IoU with higher-score person
          _det('dog', 0.70, 110, 150, 190, 260), // different class, kept
        ],
        imageWidth: imageW,
        imageHeight: imageH,
      );

      expect(result.suppressedNmsDetections, 1);
      expect(result.detections.length, 2);
      expect(result.detections.map((d) => d.modelClass), containsAll(['person', 'dog']));
    });

    test('flags partialVisibility near image boundaries', () {
      final result = filter.filter(
        objects: [
          _det('person', 0.80, 8, 60, 120, 260), // 8px < 2% of 640 (12.8px)
          _det('dog', 0.80, 200, 100, 320, 240), // well inside
        ],
        imageWidth: imageW,
        imageHeight: imageH,
      );

      final person = result.detections.firstWhere((d) => d.modelClass == 'person');
      final dog = result.detections.firstWhere((d) => d.modelClass == 'dog');
      expect(person.partialVisibility, isTrue);
      expect(dog.partialVisibility, isFalse);
    });

    test('suppresses living-class detections contained inside tv/laptop/cell phone screens', () {
      final result = filter.filter(
        objects: [
          _det('tv', 0.75, 100, 80, 340, 260),
          _det('person', 0.88, 120, 95, 220, 240), // 100% inside tv
          _det('cell phone', 0.65, 420, 100, 520, 260),
          _det('cat', 0.78, 430, 120, 510, 240), // 100% inside cell phone
          _det('person', 0.85, 360, 120, 415, 360), // real person outside screens
        ],
        imageWidth: imageW,
        imageHeight: imageH,
      );

      expect(result.suppressedScreenDetections, 2);
      expect(result.detections.length, 1);
      expect(result.detections.single.modelClass, 'person');
      expect(result.detections.single.box.left, 360.0);
    });
  });

  group('MultiObjectTracker', () {
    BioSenseTrackingSnapshot step(
      MultiObjectTracker tracker,
      List<DetectedObject> objects,
      DateTime timestamp, {
      Map<int, BioSensePosture> poses = const {},
      bool poseAvailable = false,
    }) {
      final filtered = filter.filter(
        objects: objects,
        imageWidth: imageW,
        imageHeight: imageH,
      );
      return tracker.update(
        filtered: filtered,
        imageWidth: imageW,
        imageHeight: imageH,
        timestamp: timestamp,
        poseByDetectionIndex: poses,
        poseModelAvailable: poseAvailable,
      );
    }

    test('handles empty scene, single person, multiple people, animals, and mixed counts', () {
      final tracker = MultiObjectTracker(minHitsToConfirm: 1);

      final empty = step(tracker, const [], t0);
      expect(empty.entities, isEmpty);
      expect(empty.counts.visiblePeople, 0);
      expect(empty.counts.visibleAnimals, 0);
      expect(empty.counts.activeTrackCount, 0);

      final single = step(
        tracker,
        [_det('person', 0.90, 100, 100, 180, 300)],
        t0.add(const Duration(milliseconds: 100)),
      );
      expect(single.counts.visiblePeople, 1);
      expect(single.entities.single.trackId, 'Person #1');

      final mixed = step(
        tracker,
        [
          _det('person', 0.90, 102, 100, 182, 300),
          _det('person', 0.85, 300, 100, 380, 300),
          _det('dog', 0.82, 420, 220, 500, 320),
          _det('dog', 0.78, 520, 220, 590, 320),
          _det('cat', 0.80, 40, 240, 95, 320),
        ],
        t0.add(const Duration(milliseconds: 200)),
      );

      expect(mixed.counts.visiblePeople, 2);
      expect(mixed.counts.visibleAnimals, 3);
      expect(mixed.counts.totalVisibleEntities, 5);
      expect(mixed.counts.animalCategoryCounts, {'dog': 2, 'cat': 1});
      expect(mixed.counts.activeTrackCount, 5);
    });

    test('retains occluded track briefly before expiring and separates visible vs active counts', () {
      final tracker = MultiObjectTracker(
        minHitsToConfirm: 2,
        maxMissedFrames: 2,
        maxOcclusionAge: const Duration(milliseconds: 1500),
      );

      final p1 = _det('person', 0.88, 100, 80, 180, 280);
      final d1 = _det('dog', 0.84, 300, 200, 380, 300);

      // Frame 1: unconfirmed (minHitsToConfirm = 2).
      final f1 = step(tracker, [p1, d1], t0);
      expect(f1.entities, isEmpty);

      // Frame 2: confirmed.
      final f2 = step(
        tracker,
        [p1, d1],
        t0.add(const Duration(milliseconds: 200)),
      );
      expect(f2.counts.visiblePeople, 1);
      expect(f2.counts.visibleAnimals, 1);
      expect(f2.counts.activeTrackCount, 2);

      // Frame 3: dog occluded for 1 frame; visibleAnimals drops to 0, activeTrackCount remains 2.
      final f3 = step(
        tracker,
        [p1],
        t0.add(const Duration(milliseconds: 400)),
      );
      expect(f3.counts.visiblePeople, 1);
      expect(f3.counts.visibleAnimals, 0);
      expect(f3.counts.activeTrackCount, 2);
      final occludedDog = f3.entities.firstWhere((e) => e.modelClass == 'dog');
      expect(occludedDog.visibilityStatus, BioSenseVisibilityStatus.occluded);

      // Frame 4: missed 2 frames (still within maxMissedFrames = 2).
      final f4 = step(
        tracker,
        [p1],
        t0.add(const Duration(milliseconds: 600)),
      );
      expect(f4.counts.activeTrackCount, 2);

      // Frame 5: missed 3 frames > maxMissedFrames -> dog expires.
      final f5 = step(
        tracker,
        [p1],
        t0.add(const Duration(milliseconds: 800)),
      );
      expect(f5.counts.visiblePeople, 1);
      expect(f5.counts.visibleAnimals, 0);
      expect(f5.counts.activeTrackCount, 1);
    });

    test('maintains track identities across crossing paths and suppresses overlapping duplicates', () {
      final tracker = MultiObjectTracker(minHitsToConfirm: 1);

      // Two people moving toward each other from left and right.
      final s1 = step(
        tracker,
        [
          _det('person', 0.90, 120, 100, 180, 300), // Person #1 moving right
          _det('person', 0.90, 320, 100, 380, 300), // Person #2 moving left
        ],
        t0,
      );
      expect(s1.entities.map((e) => e.trackId), ['Person #1', 'Person #2']);

      step(
        tracker,
        [
          _det('person', 0.90, 180, 100, 240, 300),
          _det('person', 0.90, 260, 100, 320, 300),
        ],
        t0.add(const Duration(milliseconds: 200)),
      );

      // Crossing frame: Person #1 now at x=250..310, Person #2 at x=190..250.
      final crossed = step(
        tracker,
        [
          _det('person', 0.90, 250, 100, 310, 300),
          _det('person', 0.90, 190, 100, 250, 300),
        ],
        t0.add(const Duration(milliseconds: 400)),
      );

      final p1After = crossed.entities.firstWhere((e) => e.trackId == 'Person #1');
      final p2After = crossed.entities.firstWhere((e) => e.trackId == 'Person #2');
      expect(p1After.boundingBox.centerX, greaterThan(p2After.boundingBox.centerX));

      // Overlapping duplicate detection below NMS threshold (IoU ~ 0.60 with Person #1)
      // when filter NMS threshold is bypassed: test tracker's own duplicate guard.
      final dupSnap = tracker.update(
        filtered: const DetectionFilterResult(
          detections: [
            FilteredBioSenseDetection(
              category: BioSenseCategory.person,
              modelClass: 'person',
              confidence: 0.90,
              box: BioSenseBox(left: 250, top: 100, right: 310, bottom: 300),
              horizontalPosition: 'center',
              partialVisibility: false,
            ),
            FilteredBioSenseDetection(
              category: BioSenseCategory.person,
              modelClass: 'person',
              confidence: 0.88,
              box: BioSenseBox(left: 190, top: 100, right: 250, bottom: 300),
              horizontalPosition: 'left',
              partialVisibility: false,
            ),
            FilteredBioSenseDetection(
              category: BioSenseCategory.person,
              modelClass: 'person',
              confidence: 0.70,
              box: BioSenseBox(left: 256, top: 105, right: 312, bottom: 298),
              horizontalPosition: 'center',
              partialVisibility: false,
            ),
          ],
        ),
        imageWidth: imageW,
        imageHeight: imageH,
        timestamp: t0.add(const Duration(milliseconds: 600)),
      );
      expect(dupSnap.suppressedDuplicateDetections, 1);
      expect(dupSnap.entities.where((e) => e.trackId.startsWith('Person')).length, 2);
    });

    test('resets session IDs cleanly on reset()', () {
      final tracker = MultiObjectTracker(minHitsToConfirm: 1);
      final first = step(
        tracker,
        [_det('person', 0.90, 100, 100, 180, 300)],
        t0,
      );
      expect(first.entities.single.trackId, 'Person #1');

      final second = step(
        tracker,
        [
          _det('person', 0.90, 100, 100, 180, 300),
          _det('person', 0.85, 300, 100, 380, 300),
        ],
        t0.add(const Duration(milliseconds: 100)),
      );
      expect(second.counts.sessionTracksCreated, 2);

      tracker.reset();

      final afterReset = step(
        tracker,
        [_det('person', 0.90, 400, 100, 480, 300)],
        t0.add(const Duration(milliseconds: 300)),
      );
      expect(afterReset.entities.single.trackId, 'Person #1');
      expect(afterReset.counts.sessionTracksCreated, 1);
    });
  });

  group('Movement analysis', () {
    test('classifies single-frame unknown, stationary, moving left, moving right, and uncertainty metadata', () {
      final tracker = MultiObjectTracker(minHitsToConfirm: 1);

      // Single frame -> unknown
      final f1 = tracker.update(
        filtered: filter.filter(
          objects: [_det('person', 0.90, 260, 100, 340, 300)],
          imageWidth: imageW,
          imageHeight: imageH,
        ),
        imageWidth: imageW,
        imageHeight: imageH,
        timestamp: t0,
      );
      expect(f1.entities.single.motionStatus, BioSenseMotionStatus.unknown);
      expect(f1.entities.single.motionDirection, BioSenseMotionDirection.unknown);
      expect(f1.entities.single.uncertaintyMetadata['camera_motion_unseparated'], isTrue);

      // Stationary (1px jitter)
      final f2 = tracker.update(
        filtered: filter.filter(
          objects: [_det('person', 0.90, 261, 100, 341, 300)],
          imageWidth: imageW,
          imageHeight: imageH,
        ),
        imageWidth: imageW,
        imageHeight: imageH,
        timestamp: t0.add(const Duration(milliseconds: 150)),
      );
      expect(f2.entities.single.motionStatus, BioSenseMotionStatus.stationary);
      expect(f2.entities.single.motionDirection, BioSenseMotionDirection.stationary);

      // Moving right
      final rightTracker = MultiObjectTracker(minHitsToConfirm: 1);
      for (var i = 0; i < 4; i++) {
        final left = 100 + i * 25;
        final snap = rightTracker.update(
          filtered: filter.filter(
            objects: [_det('person', 0.90, left, 100, left + 80, 300)],
            imageWidth: imageW,
            imageHeight: imageH,
          ),
          imageWidth: imageW,
          imageHeight: imageH,
          timestamp: t0.add(Duration(milliseconds: i * 150)),
        );
        if (i == 3) {
          expect(snap.entities.single.motionStatus, BioSenseMotionStatus.moving);
          expect(snap.entities.single.motionDirection, BioSenseMotionDirection.right);
          expect(
            snap.entities.single.uncertaintyMetadata['camera_motion_unseparated'],
            isTrue,
          );
        }
      }

      // Moving left
      final leftTracker = MultiObjectTracker(minHitsToConfirm: 1);
      for (var i = 0; i < 4; i++) {
        final left = 400 - i * 25;
        final snap = leftTracker.update(
          filtered: filter.filter(
            objects: [_det('person', 0.90, left, 100, left + 80, 300)],
            imageWidth: imageW,
            imageHeight: imageH,
          ),
          imageWidth: imageW,
          imageHeight: imageH,
          timestamp: t0.add(Duration(milliseconds: i * 150)),
        );
        if (i == 3) {
          expect(snap.entities.single.motionStatus, BioSenseMotionStatus.moving);
          expect(snap.entities.single.motionDirection, BioSenseMotionDirection.left);
        }
      }
    });
  });

  group('PoseEstimator & CoarsePostureClassifier', () {
    test('DefaultUnbundledPoseEstimator reports unavailable and never fabricates poses', () async {
      const estimator = DefaultUnbundledPoseEstimator();
      await estimator.initialize();
      expect(estimator.isModelAvailable, isFalse);
      expect(estimator.modelVersion, isNull);
      expect(await estimator.estimatePoses('nonexistent.jpg'), isEmpty);
      await estimator.dispose();
    });

    test('CoarsePostureClassifier distinguishes standing, sitting, and low-confidence unknown', () {
      const classifier = CoarsePostureClassifier();

      final standing = _buildPose(
        shoulder: (0.50, 0.20),
        hip: (0.50, 0.45),
        knee: (0.50, 0.68),
        ankle: (0.50, 0.90),
      );
      expect(classifier.classify(standing), BioSensePosture.standing);

      final sitting = _buildPose(
        shoulder: (0.45, 0.25),
        hip: (0.45, 0.50),
        knee: (0.60, 0.52),
        ankle: (0.60, 0.78),
      );
      expect(classifier.classify(sitting), BioSensePosture.sitting);

      final lowConfidence = _buildPose(
        shoulder: (0.50, 0.20),
        hip: (0.50, 0.45),
        knee: (0.50, 0.68),
        ankle: (0.50, 0.90),
        visibility: 0.30,
      );
      expect(classifier.classify(lowConfidence), BioSensePosture.unknown);
    });

    test('matchPosesToPeople assigns unambiguous box and refuses overlapping boxes', () {
      final standingPose = _buildPose(
        shoulder: (0.25, 0.25),
        hip: (0.25, 0.45),
        knee: (0.25, 0.68),
        ankle: (0.25, 0.90),
      );
      final ambiguousPose = _buildPose(
        shoulder: (0.70, 0.25),
        hip: (0.70, 0.45),
        knee: (0.70, 0.68),
        ankle: (0.70, 0.90),
      );

      BioSenseEntity personEntity(String id, BioSenseBox box) => BioSenseEntity(
            trackId: id,
            category: BioSenseCategory.person,
            modelClass: 'person',
            confidence: 0.9,
            boundingBox: box,
            horizontalPosition: box.horizontalPosition(imageW),
            firstDetectedAt: t0,
            lastDetectedAt: t0,
            visibilityStatus: BioSenseVisibilityStatus.visible,
            motionStatus: BioSenseMotionStatus.stationary,
            motionDirection: BioSenseMotionDirection.stationary,
            posture: BioSensePosture.unknown,
            evidenceSource: 'test',
            modelVersion: 'test',
          );

      final p1 = personEntity('Person #1', const BioSenseBox(left: 100, top: 80, right: 220, bottom: 440));
      // Two overlapping boxes both containing x=0.70*640=448, y=0.35*480=168
      final p2 = personEntity('Person #2', const BioSenseBox(left: 380, top: 80, right: 510, bottom: 440));
      final p3 = personEntity('Person #3', const BioSenseBox(left: 410, top: 90, right: 540, bottom: 440));

      final matched = matchPosesToPeople(
        poses: [standingPose, ambiguousPose],
        people: [p1, p2, p3],
        imageWidth: imageW,
        imageHeight: imageH,
      );

      expect(matched['Person #1'], BioSensePosture.standing);
      expect(matched['Person #2'], BioSensePosture.unknown);
      expect(matched['Person #3'], BioSensePosture.unknown);
    });
  });

  group('Coordinate transform & vision result mapping', () {
    test('uprightDetectionBox rotates raw camera boxes into upright frame', () {
      const rawBox = BioSenseBox(left: 100, top: 60, right: 200, bottom: 180);
      final rotated90 = uprightDetectionBox(
        box: rawBox,
        frameWidth: 640,
        frameHeight: 480,
        rotationDegrees: 90,
      );

      // Rotated 90° clockwise: upright size is 480x640.
      // Normalized (x, y) -> (1 - y, x), so left=480-180=300, right=480-60=420, top=100, bottom=200.
      expect(rotated90.left, closeTo(300.0, 0.001));
      expect(rotated90.top, closeTo(100.0, 0.001));
      expect(rotated90.right, closeTo(420.0, 0.001));
      expect(rotated90.bottom, closeTo(200.0, 0.001));
    });

    test('MediaPipeBioSenseLiveDetector maps ObjectDetectorResult cleanly', () {
      final result = ObjectDetectorResult(
        imageWidth: 640,
        imageHeight: 480,
        detections: [
          Detection(
            boundingBox: const BoundingBox(left: 50, top: 40, right: 150, bottom: 240),
            categories: const [
              MediaPipeCategory(index: 0, score: 0.91, categoryName: 'person'),
            ],
          ),
        ],
      );

      final mapped = MediaPipeBioSenseLiveDetector.mapObjectDetectorResult(result);
      expect(mapped.imageWidth, 640);
      expect(mapped.imageHeight, 480);
      expect(mapped.objects.length, 1);
      expect(mapped.objects.single.label, 'person');
      expect(mapped.objects.single.score, closeTo(0.91, 1e-6));
      expect(mapped.objects.single.left, 50);
    });
  });
}
