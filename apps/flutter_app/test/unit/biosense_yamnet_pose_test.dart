import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:neurosense_x/features/biosense/data/audio_features.dart';
import 'package:neurosense_x/features/biosense/data/biosense_pose_service.dart';
import 'package:neurosense_x/features/biosense/domain/audio_events.dart';
import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/biosense/domain/pose_estimator.dart';

WavAudioData _generateToneWav({
  int sampleRate = 16000,
  double durationSeconds = 1.0,
  double Function(double t)? signalAt,
}) {
  final count = (sampleRate * durationSeconds).round();
  final samples = Float64List(count);
  for (var i = 0; i < count; i++) {
    final t = i / sampleRate;
    samples[i] = signalAt == null ? 0.0 : signalAt(t);
  }
  return WavAudioData(rate: sampleRate, channels: 1, samples: samples);
}

List<NormalizedLandmark> _buildNormalizedLandmarks({
  required (double, double) shoulder,
  required (double, double) hip,
  required (double, double) knee,
  required (double, double) ankle,
  double? visibility = 0.95,
  double? presence = 0.95,
}) {
  final landmarks = List<NormalizedLandmark>.generate(
    33,
    (_) => const NormalizedLandmark(
      x: 0.0,
      y: 0.0,
      z: 0.0,
      visibility: 0.0,
      presence: 0.0,
    ),
  );

  void setPair(int leftIdx, int rightIdx, (double, double) center) {
    landmarks[leftIdx] = NormalizedLandmark(
      x: center.$1 - 0.03,
      y: center.$2,
      z: 0.0,
      visibility: visibility,
      presence: presence,
    );
    landmarks[rightIdx] = NormalizedLandmark(
      x: center.$1 + 0.03,
      y: center.$2,
      z: 0.0,
      visibility: visibility,
      presence: presence,
    );
  }

  setPair(
    CoarsePostureClassifier.leftShoulderIndex,
    CoarsePostureClassifier.rightShoulderIndex,
    shoulder,
  );
  setPair(
    CoarsePostureClassifier.leftHipIndex,
    CoarsePostureClassifier.rightHipIndex,
    hip,
  );
  setPair(
    CoarsePostureClassifier.leftKneeIndex,
    CoarsePostureClassifier.rightKneeIndex,
    knee,
  );
  setPair(
    CoarsePostureClassifier.leftAnkleIndex,
    CoarsePostureClassifier.rightAnkleIndex,
    ankle,
  );
  return landmarks;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('YamnetAudioEventClassifier', () {
    test('catalog marks YAMNet as bundled 521-class Apache 2.0 multi-label model', () {
      const spec = AudioModelResearchCatalog.yamnetAudioSet;
      expect(spec.bundled, isTrue);
      expect(spec.approximateSizeMb, 3.9);
      expect(spec.license, 'Apache 2.0');
      expect(spec.classCount, 521);
      expect(spec.sampleRateHz, 16000);
      expect(spec.windowSeconds, 0.975);
      expect(spec.isMultiLabel, isTrue);
      expect(spec.statusNote, contains('Bundled Apache 2.0 521-class AudioSet'));
    });

    test('returns uncertain on near-silence without calling channel or invoker', () async {
      var invokerCalled = false;
      var initializerCalled = false;
      final classifier = YamnetAudioEventClassifier(
        initializer: () async {
          initializerCalled = true;
        },
        invoker: (samples, sampleRate) async {
          invokerCalled = true;
          return const {};
        },
        clock: () => DateTime.utc(2026, 11, 27, 12, 0, 0),
      );

      final silentWav = _generateToneWav(sampleRate: 16000, durationSeconds: 1.0);
      final diagnostics = analyzeAudioDiagnostics(silentWav);
      expect(diagnostics.isNearSilence, isTrue);

      final result = await classifier.classify(silentWav, const [], diagnostics);

      expect(initializerCalled, isFalse);
      expect(invokerCalled, isFalse);
      expect(result.isMultiLabel, isTrue);
      expect(result.isUncertain, isTrue);
      expect(result.topPrediction, isNull);
      expect(result.predictions, isEmpty);
      expect(result.uncertainReason, contains('near silence'));
      expect(result.reportedModelAccuracy, 0.0);
      expect(result.reportedMacroF1, 0.0);
      expect(result.datasetSource, contains('Google AudioSet YAMNet'));
    });

    test('parses, filters (<0.05), and sorts multi-label predictions', () async {
      final classifier = YamnetAudioEventClassifier(
        invoker: (samples, sampleRate) async {
          expect(sampleRate, 44100);
          expect(samples.length, 44100);
          return {
            'supportedClassCount': 521,
            'predictions': [
              {'label': 'Dog', 'confidence': 0.58},
              {'label': 'Speech', 'confidence': 0.84},
              {'label': 'Noise', 'confidence': 0.03}, // below 0.05 filter
              {'label': 'Bark', 'confidence': 0.41},
            ],
          };
        },
        clock: () => DateTime.utc(2026, 11, 27, 12, 0, 0),
      );

      final wav = _generateToneWav(
        sampleRate: 44100,
        durationSeconds: 1.0,
        signalAt: (t) => 0.25 * math.sin(2 * math.pi * 500 * t),
      );
      final diagnostics = analyzeAudioDiagnostics(wav);
      final result = await classifier.classify(wav, const [], diagnostics);

      expect(classifier.modelVersion, 'yamnet-audioset-tflite');
      expect(classifier.isMultiLabel, isTrue);
      expect(classifier.supportedClassCount, 521);
      expect(result.isMultiLabel, isTrue);
      expect(result.isUncertain, isFalse);
      expect(result.topPrediction?.label, 'Speech');
      expect(result.topPrediction?.confidence, closeTo(0.84, 1e-6));
      expect(
        result.predictions.map((p) => p.label).toList(),
        ['Speech', 'Dog', 'Bark'],
      );
      expect(result.reportedModelAccuracy, 0.0);
      expect(result.reportedMacroF1, 0.0);
    });

    test('marks sub-threshold outputs uncertain while preserving >= 0.05 candidates', () async {
      final classifier = YamnetAudioEventClassifier(
        confidenceThreshold: 0.25,
        invoker: (samples, sampleRate) async => {
          'predictions': [
            {'label': 'Music', 'confidence': 0.18},
            {'label': 'Speech', 'confidence': 0.11},
          ],
        },
      );

      final wav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 1.0,
        signalAt: (t) => 0.2 * math.sin(2 * math.pi * 440 * t),
      );
      final result = await classifier.classify(
        wav,
        const [],
        analyzeAudioDiagnostics(wav),
      );

      expect(result.isUncertain, isTrue);
      expect(result.topPrediction?.label, 'Music');
      expect(result.topPrediction?.uncertain, isTrue);
      expect(result.predictions.length, 2);
      expect(result.uncertainReason, contains('below the 25% threshold'));
    });

    test('invokes MethodChannel initialize and classifySamples payloads', () async {
      const channel = MethodChannel('test.neurosense.yamnet');
      final recordedCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call.method);
        if (call.method == 'initialize') {
          return {'supportedClassCount': 521};
        }
        if (call.method == 'classifySamples') {
          final args = call.arguments as Map<dynamic, dynamic>;
          expect(args['sampleRate'], 16000);
          expect((args['samples'] as List).length, 16000);
          return {
            'supportedClassCount': 521,
            'predictions': [
              {'label': 'Conversation', 'confidence': 0.62},
            ],
          };
        }
        if (call.method == 'dispose') {
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final classifier = YamnetAudioEventClassifier(channel: channel);
      final wav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 1.0,
        signalAt: (t) => 0.3 * math.sin(2 * math.pi * 600 * t),
      );
      final result = await classifier.classify(
        wav,
        const [],
        analyzeAudioDiagnostics(wav),
      );
      await classifier.dispose();

      expect(recordedCalls, ['initialize', 'classifySamples', 'dispose']);
      expect(result.isUncertain, isFalse);
      expect(result.topPrediction?.label, 'Conversation');
    });
  });

  group('MediaPipePoseEstimator', () {
    test('reports bundled Lite pose model metadata', () {
      final estimator = MediaPipePoseEstimator();
      expect(estimator.isModelAvailable, isTrue);
      expect(estimator.modelVersion, 'pose-landmarker-lite-fp16-v1');
      expect(estimator.modelAssetPath, 'assets/mediapipe/pose_landmarker_lite.task');
    });

    test('maps PoseLandmarkerResult 33 landmarks and defaults null visibility/presence to 1.0', () {
      final landmarks = _buildNormalizedLandmarks(
        shoulder: (0.25, 0.20),
        hip: (0.25, 0.45),
        knee: (0.25, 0.68),
        ankle: (0.25, 0.90),
        visibility: null,
        presence: null,
      );
      final result = PoseLandmarkerResult(
        poseLandmarks: [landmarks],
        poseWorldLandmarks: const [],
        imageWidth: 640,
        imageHeight: 480,
      );

      final poses = MediaPipePoseEstimator.mapPoseLandmarkerResult(result);
      expect(poses.length, 1);
      expect(poses.single.landmarks.length, 33);
      final leftShoulder =
          poses.single.landmarks[CoarsePostureClassifier.leftShoulderIndex];
      expect(leftShoulder.x, closeTo(0.22, 1e-6));
      expect(leftShoulder.y, closeTo(0.20, 1e-6));
      expect(leftShoulder.visibility, 1.0);
      expect(leftShoulder.presence, 1.0);
    });

    test('integrates mapped 33-landmark poses with CoarsePostureClassifier and matchPosesToPeople', () async {
      final standingLandmarks = _buildNormalizedLandmarks(
        shoulder: (0.25, 0.20),
        hip: (0.25, 0.45),
        knee: (0.25, 0.68),
        ankle: (0.25, 0.90),
      );
      final sittingLandmarks = _buildNormalizedLandmarks(
        shoulder: (0.75, 0.25),
        hip: (0.75, 0.50),
        knee: (0.90, 0.52),
        ankle: (0.90, 0.78),
      );
      final mpResult = PoseLandmarkerResult(
        poseLandmarks: [standingLandmarks, sittingLandmarks],
        poseWorldLandmarks: const [],
        imageWidth: 640,
        imageHeight: 480,
      );

      final estimator = MediaPipePoseEstimator(
        testEstimator: (_) async =>
            MediaPipePoseEstimator.mapPoseLandmarkerResult(mpResult),
      );
      await estimator.initialize();
      final poses = await estimator.estimatePoses('frame.jpg');
      expect(poses.length, 2);

      const classifier = CoarsePostureClassifier();
      expect(classifier.classify(poses[0]), BioSensePosture.standing);
      expect(classifier.classify(poses[1]), BioSensePosture.sitting);

      final now = DateTime.utc(2026, 11, 27, 12, 0, 0);
      BioSenseEntity person(String id, BioSenseBox box) => BioSenseEntity(
            trackId: id,
            category: BioSenseCategory.person,
            modelClass: 'person',
            confidence: 0.9,
            boundingBox: box,
            horizontalPosition: box.horizontalPosition(640),
            firstDetectedAt: now,
            lastDetectedAt: now,
            visibilityStatus: BioSenseVisibilityStatus.visible,
            motionStatus: BioSenseMotionStatus.stationary,
            motionDirection: BioSenseMotionDirection.stationary,
            posture: BioSensePosture.unknown,
            evidenceSource: 'camera',
            modelVersion: BioSenseVisualCatalog.detectorModelVersion,
          );

      final matched = matchPosesToPeople(
        poses: poses,
        people: [
          person('Person #1', const BioSenseBox(left: 100, top: 60, right: 220, bottom: 450)),
          person('Person #2', const BioSenseBox(left: 410, top: 80, right: 610, bottom: 420)),
        ],
        imageWidth: 640,
        imageHeight: 480,
      );

      expect(matched['Person #1'], BioSensePosture.standing);
      expect(matched['Person #2'], BioSensePosture.sitting);

      await estimator.dispose();
      await estimator.dispose();
    });
  });
}
