import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/core/inference/manifest_model.dart';
import 'package:neurosense_x/core/inference/mlp_engine.dart';
import 'package:neurosense_x/features/biosense/data/audio_features.dart';
import 'package:neurosense_x/features/biosense/domain/audio_events.dart';
import 'package:neurosense_x/features/biosense/domain/biosense_entity.dart';
import 'package:neurosense_x/features/biosense/domain/environment_summary.dart';
import 'package:neurosense_x/features/biosense/domain/multimodal_fusion.dart';
import 'package:neurosense_x/features/biosense/domain/voice_activity_detector.dart';

Uint8List _encodePcm16Wav({
  required int sampleRate,
  required int channels,
  required List<int> interleavedInt16Samples,
}) {
  final dataLength = interleavedInt16Samples.length * 2;
  final totalLength = 44 + dataLength;
  final bytes = Uint8List(totalLength);
  final view = ByteData.view(bytes.buffer);

  void writeAscii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes[offset + i] = value.codeUnitAt(i);
    }
  }

  writeAscii(0, 'RIFF');
  view.setUint32(4, totalLength - 8, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little); // PCM
  view.setUint16(22, channels, Endian.little);
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * channels * 2, Endian.little);
  view.setUint16(32, channels * 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  view.setUint32(40, dataLength, Endian.little);

  for (var i = 0; i < interleavedInt16Samples.length; i++) {
    view.setInt16(44 + i * 2, interleavedInt16Samples[i], Endian.little);
  }
  return bytes;
}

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

MlpEngine _buildMockEsc50Engine({String winningClass = 'dog'}) {
  const classes = Esc50AudioEventClassifier.defaultSupportedClasses;
  final winIndex = classes.indexOf(winningClass);
  final biases = List<double>.generate(
    classes.length,
    (i) => i == winIndex ? 4.0 : -1.0,
  );
  final weights = List<List<double>>.generate(
    26,
    (_) => List<double>.filled(classes.length, 0.0),
  );
  return MlpEngine(
    ManifestModel(
      name: 'biosense-esc50-animal-mlp',
      modelVersion: Esc50AudioEventClassifier.defaultModelVersion,
      inputSize: 26,
      layers: [
        DenseLayer(
          units: classes.length,
          activation: 'softmax',
          weights: weights,
          biases: biases,
        ),
      ],
      labels: classes,
      mean: const [],
      standardDeviation: const [],
      outputActivation: 'softmax',
      metrics: const {
        'accuracy': 0.4337,
        'macro_f1': 0.4300,
      },
    ),
  );
}

BioSenseEntity _entity({
  required String trackId,
  required BioSenseCategory category,
  required String modelClass,
  double confidence = 0.85,
  String horizontalPosition = 'center',
  BioSensePosture posture = BioSensePosture.unknown,
  BioSenseVisibilityStatus visibilityStatus = BioSenseVisibilityStatus.visible,
  BioSenseMotionStatus motionStatus = BioSenseMotionStatus.stationary,
  bool partialVisibility = false,
}) {
  final now = DateTime.utc(2026, 11, 27, 12, 0, 0);
  return BioSenseEntity(
    trackId: trackId,
    category: category,
    modelClass: modelClass,
    confidence: confidence,
    boundingBox: const BioSenseBox(left: 10, top: 10, right: 110, bottom: 210),
    horizontalPosition: horizontalPosition,
    firstDetectedAt: now,
    lastDetectedAt: now,
    visibilityStatus: visibilityStatus,
    motionStatus: motionStatus,
    motionDirection: BioSenseMotionDirection.stationary,
    posture: posture,
    evidenceSource: 'camera',
    modelVersion: BioSenseVisualCatalog.detectorModelVersion,
    partialVisibility: partialVisibility,
  );
}

void main() {
  group('Audio pipeline upgrade & diagnostics', () {
    test('wavBytesToFeaturesAndDiagnostics preserves 26-MFCC parity on test_audio.wav', () {
      final bytes = Uint8List.fromList(
        File('test/fixtures/test_audio.wav').readAsBytesSync(),
      );
      final expected = (jsonDecode(
            File('test/fixtures/audio_features.json').readAsStringSync(),
          )['features'] as List)
          .map((value) => (value as num).toDouble())
          .toList();

      final bundle = wavBytesToFeaturesAndDiagnostics(bytes);
      expect(bundle.features.length, 26);
      for (var i = 0; i < 26; i++) {
        expect(
          (bundle.features[i] - expected[i]).abs(),
          lessThanOrEqualTo(1e-5),
        );
      }
      expect(bundle.diagnostics.sampleRate, bundle.wav.rate);
      expect(bundle.diagnostics.channels, bundle.wav.channels);
      expect(bundle.diagnostics.duration, bundle.wav.duration);
      expect(bundle.diagnostics.isNearSilence, isFalse);
      expect(bundle.diagnostics.isClipped, isFalse);
    });

    test('detects near-silence and clipping accurately', () {
      final silentWav = _generateToneWav(sampleRate: 16000, durationSeconds: 0.5);
      final silentDiag = analyzeAudioDiagnostics(silentWav);
      expect(silentDiag.rmsDb, lessThan(-55.0));
      expect(silentDiag.isNearSilence, isTrue);
      expect(silentDiag.isClipped, isFalse);

      final clippedWav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 0.5,
        signalAt: (t) => math.sin(2 * math.pi * 440 * t) >= 0 ? 1.0 : -1.0,
      );
      final clippedDiag = analyzeAudioDiagnostics(clippedWav);
      expect(clippedDiag.clippedSampleRatio, greaterThan(0.01));
      expect(clippedDiag.isClipped, isTrue);
      expect(clippedDiag.isNearSilence, isFalse);
    });

    test('downmixes stereo 16-bit PCM cleanly and rejects >2 channels', () {
      const sampleRate = 16000;
      const frames = 1600;
      final stereoSamples = <int>[];
      for (var i = 0; i < frames; i++) {
        // Left = +16000, Right = -8000 => average = +4000 / 32768.
        stereoSamples.add(16000);
        stereoSamples.add(-8000);
      }
      final stereoBytes = _encodePcm16Wav(
        sampleRate: sampleRate,
        channels: 2,
        interleavedInt16Samples: stereoSamples,
      );
      final parsed = parseWavAudio(stereoBytes);
      expect(parsed.channels, 2);
      expect(parsed.rate, sampleRate);
      expect(parsed.samples.length, frames);
      expect(parsed.samples.first, closeTo(4000 / 32768.0, 1e-6));

      final threeChannelBytes = _encodePcm16Wav(
        sampleRate: sampleRate,
        channels: 3,
        interleavedInt16Samples: List<int>.filled(300, 0),
      );
      expect(
        () => parseWavAudio(threeChannelBytes),
        throwsA(isA<AudioFeatureException>()),
      );
    });
  });

  group('VoiceActivityDetector', () {
    const vad = VoiceActivityDetector();

    test('detects speech on modulated 1 kHz + 400 Hz speech-band signal', () {
      final speechWav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 1.0,
        signalAt: (t) {
          // Envelope modulation simulating syllables in speech range.
          final env = 0.5 * (1.0 + math.sin(2 * math.pi * 3.0 * t));
          return env *
              0.25 *
              (0.6 * math.sin(2 * math.pi * 1000 * t) +
                  0.4 * math.sin(2 * math.pi * 400 * t));
        },
      );
      final result = vad.detect(speechWav);
      expect(result.status, VoiceActivityStatus.speechDetected);
      expect(result.speechFrameRatio, greaterThanOrEqualTo(0.20));
      expect(result.peakRmsDb, greaterThan(-45.0));
      expect(result.analyzedFrames, greaterThan(20));
      expect(result.disclosure.toLowerCase(), contains('no speaker identification'));
      expect(result.disclosure.toLowerCase(), contains('speaker counting'));
    });

    test('returns noSpeech on pure silence', () {
      final silentWav = _generateToneWav(sampleRate: 16000, durationSeconds: 1.0);
      final result = vad.detect(silentWav);
      expect(result.status, VoiceActivityStatus.noSpeech);
      expect(result.speechFrameRatio, 0.0);
      expect(result.peakRmsDb, lessThanOrEqualTo(-55.0));
    });

    test('returns uncertain on borderline low-SNR or short clips', () {
      // Very quiet speech-band signal (-51 dBFS: between -55 and -45 dB).
      final lowSnrWav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 1.0,
        signalAt: (t) =>
            0.004 *
            (0.6 * math.sin(2 * math.pi * 1000 * t) +
                0.4 * math.sin(2 * math.pi * 400 * t)),
      );
      final lowSnrResult = vad.detect(lowSnrWav);
      expect(lowSnrResult.status, VoiceActivityStatus.uncertain);

      // Too short clip (< 5 frames).
      final shortWav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 0.04,
        signalAt: (t) => 0.3 * math.sin(2 * math.pi * 1000 * t),
      );
      final shortResult = vad.detect(shortWav);
      expect(shortResult.status, VoiceActivityStatus.uncertain);
    });
  });

  group('AudioEventClassifier & AudioModelResearchCatalog', () {
    test('returns uncertain without forcing a class on near-silence', () async {
      final classifier = Esc50AudioEventClassifier(
        engine: _buildMockEsc50Engine(winningClass: 'dog'),
        clock: () => DateTime.utc(2026, 11, 27, 12, 0, 0),
      );
      final silentWav = _generateToneWav(sampleRate: 16000, durationSeconds: 1.0);
      final diagnostics = analyzeAudioDiagnostics(silentWav);
      final result = await classifier.classify(
        silentWav,
        List<double>.filled(26, 0.0),
        diagnostics,
      );

      expect(result.isUncertain, isTrue);
      expect(result.topPrediction, isNull);
      expect(result.predictions, isEmpty);
      expect(result.uncertainReason, contains('near silence'));
      expect(result.reportedModelAccuracy, 0.4337);
      expect(result.reportedMacroF1, 0.4300);
    });

    test('returns Esc50 metadata and sorted predictions on valid audio', () async {
      final classifier = Esc50AudioEventClassifier(
        engine: _buildMockEsc50Engine(winningClass: 'dog'),
        clock: () => DateTime.utc(2026, 11, 27, 12, 0, 0),
      );
      final wav = _generateToneWav(
        sampleRate: 16000,
        durationSeconds: 1.0,
        signalAt: (t) => 0.25 * math.sin(2 * math.pi * 600 * t),
      );
      final diagnostics = analyzeAudioDiagnostics(wav);
      final result = await classifier.classify(
        wav,
        List<double>.filled(26, 0.1),
        diagnostics,
      );

      expect(result.modelVersion, Esc50AudioEventClassifier.defaultModelVersion);
      expect(result.reportedModelAccuracy, 0.4337);
      expect(result.reportedMacroF1, 0.4300);
      expect(result.isMultiLabel, isFalse);
      expect(result.isUncertain, isFalse);
      expect(result.topPrediction?.label, 'dog');
      expect(result.topPrediction?.confidence, greaterThan(0.5));
      expect(result.predictions.length, 10);
    });

    test('declares unbundled YAMNet research specification', () {
      expect(AudioModelResearchCatalog.yamnetAudioSet.bundled, isFalse);
      expect(AudioModelResearchCatalog.yamnetAudioSet.approximateSizeMb, 3.7);
      expect(AudioModelResearchCatalog.yamnetAudioSet.license, 'Apache 2.0');
      expect(AudioModelResearchCatalog.yamnetAudioSet.classCount, 521);
      expect(AudioModelResearchCatalog.yamnetAudioSet.sampleRateHz, 16000);
      expect(AudioModelResearchCatalog.yamnetAudioSet.windowSeconds, 0.975);
      expect(AudioModelResearchCatalog.yamnetAudioSet.isMultiLabel, isTrue);
    });
  });

  group('MultimodalFusionEngine & EnvironmentSummaryEngine', () {
    const fusion = MultimodalFusionEngine();
    const summarizer = EnvironmentSummaryEngine();
    final baseTime = DateTime.utc(2026, 11, 27, 12, 0, 0);

    AudioClassificationResult makeAudioResult({
      required DateTime timestamp,
      String label = 'dog',
      double confidence = 0.78,
      bool isUncertain = false,
      String? uncertainReason,
    }) {
      return AudioClassificationResult(
        modelVersion: Esc50AudioEventClassifier.defaultModelVersion,
        datasetSource: Esc50AudioEventClassifier.defaultDatasetSource,
        reportedModelAccuracy: 0.4337,
        reportedMacroF1: 0.4300,
        predictions: isUncertain
            ? const []
            : [AudioClassScore(label: label, confidence: confidence)],
        topPrediction: isUncertain
            ? null
            : AudioClassScore(label: label, confidence: confidence),
        isMultiLabel: false,
        isUncertain: isUncertain,
        uncertainReason: uncertainReason,
        timestamp: timestamp,
      );
    }

    test('expires audio and VAD evidence older than 8 seconds', () {
      final audio = makeAudioResult(timestamp: baseTime);
      const vad = VoiceActivityResult(
        status: VoiceActivityStatus.speechDetected,
        speechFrameRatio: 0.45,
        peakRmsDb: -20.0,
        meanRmsDb: -26.0,
        analyzedFrames: 50,
      );

      final fresh = fusion.fuse(
        mode: BioSenseOperatingMode.multimodal,
        now: baseTime.add(const Duration(seconds: 8)),
        audioResult: audio,
        voiceActivity: vad,
      );
      expect(fresh.audioExpired, isFalse);
      expect(fresh.audioResult, isNotNull);
      expect(fresh.voiceActivity, isNotNull);

      final expired = fusion.fuse(
        mode: BioSenseOperatingMode.multimodal,
        now: baseTime.add(const Duration(seconds: 9)),
        audioResult: audio,
        voiceActivity: vad,
      );
      expect(expired.audioExpired, isTrue);
      expect(expired.audioResult, isNull);
      expect(expired.voiceActivity, isNull);
      expect(expired.audioConfidenceNote, contains('expired'));
    });

    test('never adds audio bark to visual dog count and keeps confidences separate', () {
      final dogEntity = _entity(
        trackId: 'Dog #1',
        category: BioSenseCategory.animal,
        modelClass: 'dog',
        confidence: 0.88,
        horizontalPosition: 'center',
      );
      final audio = makeAudioResult(
        timestamp: baseTime,
        label: 'dog',
        confidence: 0.74,
      );

      final fused = fusion.fuse(
        mode: BioSenseOperatingMode.multimodal,
        now: baseTime.add(const Duration(seconds: 2)),
        counts: const BioSenseCounts(
          visiblePeople: 0,
          visibleAnimals: 1,
          animalCategoryCounts: {'dog': 1},
          activeTrackCount: 1,
          sessionTracksCreated: 1,
        ),
        entities: [dogEntity],
        audioResult: audio,
      );

      expect(fused.counts.visibleAnimals, 1);
      expect(fused.visualConfidenceNote, contains('88%'));
      expect(fused.audioConfidenceNote, contains('74%'));
      expect(fused.visualConfidenceNote, isNot(contains('74%')));
      expect(fused.audioConfidenceNote, isNot(contains('88%')));
      expect(
        fused.uncertaintyIndicators.any(
          (note) => note.contains('not attributed to a specific visible animal'),
        ),
        isTrue,
      );
      expect(fused.summaryText, contains('One dog is visible near the center.'));
      expect(fused.summaryText, contains('A possible dog sound was also detected.'));
    });

    test('handles mode-specific behavior across all operating modes', () {
      final person = _entity(
        trackId: 'Person #1',
        category: BioSenseCategory.person,
        modelClass: 'person',
      );
      final audio = makeAudioResult(timestamp: baseTime, label: 'cat');

      final audioOnly = fusion.fuse(
        mode: BioSenseOperatingMode.audioScan,
        now: baseTime,
        counts: const BioSenseCounts(visiblePeople: 1),
        entities: [person],
        audioResult: audio,
      );
      expect(audioOnly.counts.totalVisibleEntities, 0);
      expect(audioOnly.entities, isEmpty);
      expect(audioOnly.summaryText, 'A possible cat sound was detected.');

      final liveVision = fusion.fuse(
        mode: BioSenseOperatingMode.liveVision,
        now: baseTime,
        counts: const BioSenseCounts(visiblePeople: 1),
        entities: [person],
      );
      expect(liveVision.audioConfidenceNote, contains('inactive'));
      expect(liveVision.summaryText, 'One person is visible near the center.');

      final snapshot = fusion.fuse(
        mode: BioSenseOperatingMode.snapshot,
        now: baseTime,
        counts: const BioSenseCounts(visiblePeople: 1),
        entities: [person],
      );
      expect(snapshot.visualConfidenceNote, contains('single-frame snapshot'));
      expect(snapshot.audioConfidenceNote, contains('Snapshot mode'));
    });

    test('EnvironmentSummaryEngine produces expected deterministic sentences', () {
      final emptyState = fusion.fuse(
        mode: BioSenseOperatingMode.liveVision,
        now: baseTime,
      );
      expect(
        summarizer.summarize(emptyState),
        'No supported people or animals were detected in the current camera frame.',
      );

      final mixedCountsState = fusion.fuse(
        mode: BioSenseOperatingMode.liveVision,
        now: baseTime,
        counts: const BioSenseCounts(
          visiblePeople: 2,
          visibleAnimals: 1,
          animalCategoryCounts: {'dog': 1},
        ),
      );
      expect(
        summarizer.summarize(mixedCountsState),
        'Two people and one dog are visible.',
      );

      final postureState = fusion.fuse(
        mode: BioSenseOperatingMode.liveVision,
        now: baseTime,
        counts: const BioSenseCounts(visiblePeople: 3),
        entities: [
          _entity(
            trackId: 'Person #1',
            category: BioSenseCategory.person,
            modelClass: 'person',
            horizontalPosition: 'left',
            posture: BioSensePosture.standing,
          ),
          _entity(
            trackId: 'Person #2',
            category: BioSenseCategory.person,
            modelClass: 'person',
            horizontalPosition: 'center',
            posture: BioSensePosture.unknown,
          ),
          _entity(
            trackId: 'Person #3',
            category: BioSenseCategory.person,
            modelClass: 'person',
            horizontalPosition: 'center',
            posture: BioSensePosture.unknown,
          ),
        ],
      );
      expect(
        summarizer.summarize(postureState),
        'One person is standing on the left. Two people are visible near the center.',
      );

      final unknownPostureLeftState = fusion.fuse(
        mode: BioSenseOperatingMode.liveVision,
        now: baseTime,
        counts: const BioSenseCounts(visiblePeople: 1),
        entities: [
          _entity(
            trackId: 'Person #1',
            category: BioSenseCategory.person,
            modelClass: 'person',
            horizontalPosition: 'left',
            posture: BioSensePosture.unknown,
          ),
        ],
      );
      expect(
        summarizer.summarize(unknownPostureLeftState),
        'One person is visible on the left.',
      );

      final speechAndUncertainAudio = fusion.fuse(
        mode: BioSenseOperatingMode.audioScan,
        now: baseTime,
        audioResult: makeAudioResult(
          timestamp: baseTime,
          isUncertain: true,
          uncertainReason: 'Low confidence',
        ),
        voiceActivity: const VoiceActivityResult(
          status: VoiceActivityStatus.speechDetected,
          speechFrameRatio: 0.5,
          peakRmsDb: -18.0,
          meanRmsDb: -24.0,
          analyzedFrames: 40,
        ),
      );
      expect(
        summarizer.summarize(speechAndUncertainAudio),
        'Audio scan result was too uncertain to report an animal sound class. '
        'Possible human speech activity was detected (speaker count not estimated).',
      );
    });
  });
}
