import 'dart:math' as math;

import '../data/audio_features.dart';

/// Coarse voice activity decision without speaker identification or counting.
enum VoiceActivityStatus { speechDetected, noSpeech, uncertain }

/// Output of pure-Dart DSP voice activity detection over [WavAudioData].
class VoiceActivityResult {
  const VoiceActivityResult({
    required this.status,
    required this.speechFrameRatio,
    required this.peakRmsDb,
    required this.meanRmsDb,
    required this.analyzedFrames,
    this.disclosure = defaultDisclosure,
    this.timestamp,
  });

  static const String defaultDisclosure =
      'Voice activity estimation only; no speaker identification, voiceprinting, or speaker counting is performed.';

  final VoiceActivityStatus status;
  final double speechFrameRatio;
  final double peakRmsDb;
  final double meanRmsDb;
  final int analyzedFrames;
  final String disclosure;
  final DateTime? timestamp;
}

/// Pure-Dart DSP Voice Activity Detector over decoded [WavAudioData].
///
/// Uses 25 ms Hamming-windowed frames with 10 ms hop, evaluating:
/// 1. Frame RMS energy above an adaptive noise floor,
/// 2. Speech-band spectral energy ratio in `300 Hz – 3400 Hz`, and
/// 3. Zero-crossing rate converted to equivalent Hz in plausible speech range.
///
/// Never performs speaker identification, voiceprinting, or speaker counting.
class VoiceActivityDetector {
  const VoiceActivityDetector({
    this.speechLowHz = 300.0,
    this.speechHighHz = 3400.0,
    this.minSpeechBandRatio = 0.55,
    this.minSpeechFrameRatio = 0.20,
    this.minPeakRmsDb = -45.0,
    this.silenceRmsDbThreshold = -55.0,
  });

  final double speechLowHz;
  final double speechHighHz;
  final double minSpeechBandRatio;
  final double minSpeechFrameRatio;
  final double minPeakRmsDb;
  final double silenceRmsDbThreshold;

  VoiceActivityResult detect(WavAudioData wav, {DateTime? timestamp}) {
    final samples = wav.samples;
    if (wav.rate <= 0 || samples.isEmpty) {
      return VoiceActivityResult(
        status: VoiceActivityStatus.uncertain,
        speechFrameRatio: 0.0,
        peakRmsDb: -120.0,
        meanRmsDb: -120.0,
        analyzedFrames: 0,
        timestamp: timestamp,
      );
    }

    final frameSize = (wav.rate * 0.025).round();
    final hop = math.max(1, (wav.rate * 0.010).round());
    if (frameSize < 16 || samples.length < frameSize) {
      return VoiceActivityResult(
        status: VoiceActivityStatus.uncertain,
        speechFrameRatio: 0.0,
        peakRmsDb: -120.0,
        meanRmsDb: -120.0,
        analyzedFrames: 0,
        timestamp: timestamp,
      );
    }

    final nfft = 1 << ((math.log(frameSize - 1) / math.ln2).floor() + 1);
    final window = List<double>.generate(
      frameSize,
      (i) => 0.54 - 0.46 * math.cos(2 * math.pi * i / (frameSize - 1)),
    );

    final frameRmsDbList = <double>[];
    final frameSpeechBandRatios = <double>[];
    final frameZcrHzList = <double>[];

    final nyquistBins = nfft ~/ 2;
    for (var start = 0; start + frameSize <= samples.length; start += hop) {
      var sumSquares = 0.0;
      var crossings = 0;
      var prev = samples[start];
      for (var i = 0; i < frameSize; i++) {
        final s = samples[start + i];
        sumSquares += s * s;
        if (i > 0 && ((prev >= 0 && s < 0) || (prev < 0 && s >= 0))) {
          crossings++;
        }
        prev = s;
      }

      final rms = math.sqrt(sumSquares / frameSize);
      final frameRmsDb = 20.0 * math.log(math.max(rms, 1e-6)) / math.ln10;
      final zcrHz = crossings * wav.rate / (2.0 * (frameSize - 1));

      final re = List<double>.filled(nfft, 0.0);
      final im = List<double>.filled(nfft, 0.0);
      for (var i = 0; i < frameSize; i++) {
        re[i] = samples[start + i] * window[i];
      }
      computeFft(re, im);

      var totalEnergy = 0.0;
      var speechEnergy = 0.0;
      for (var k = 1; k <= nyquistBins; k++) {
        final power = re[k] * re[k] + im[k] * im[k];
        totalEnergy += power;
        final freq = k * wav.rate / nfft;
        if (freq >= speechLowHz && freq <= speechHighHz) {
          speechEnergy += power;
        }
      }
      final bandRatio = totalEnergy > 1e-12 ? speechEnergy / totalEnergy : 0.0;

      frameRmsDbList.add(frameRmsDb);
      frameSpeechBandRatios.add(bandRatio);
      frameZcrHzList.add(zcrHz);
    }

    final analyzedFrames = frameRmsDbList.length;
    if (analyzedFrames == 0) {
      return VoiceActivityResult(
        status: VoiceActivityStatus.uncertain,
        speechFrameRatio: 0.0,
        peakRmsDb: -120.0,
        meanRmsDb: -120.0,
        analyzedFrames: 0,
        timestamp: timestamp,
      );
    }

    final sortedDb = List<double>.of(frameRmsDbList)..sort();
    final noiseFloorDb = sortedDb[(sortedDb.length * 0.15).floor()];
    final peakRmsDb = sortedDb.last;
    final meanRmsDb =
        frameRmsDbList.reduce((a, b) => a + b) / frameRmsDbList.length;

    var activeSpeechFrames = 0;
    var lowSnrSpeechFrames = 0;
    for (var i = 0; i < analyzedFrames; i++) {
      final db = frameRmsDbList[i];
      final bandRatio = frameSpeechBandRatios[i];
      final zcrHz = frameZcrHzList[i];
      final plausibleSpeechSpectral =
          bandRatio >= minSpeechBandRatio && zcrHz >= 50.0 && zcrHz <= 4500.0;
      if (!plausibleSpeechSpectral) continue;

      final aboveNoiseFloor = noiseFloorDb >= minPeakRmsDb || db > noiseFloorDb + 6.0;
      if (db > -48.0 && aboveNoiseFloor) {
        activeSpeechFrames++;
      } else if (db > silenceRmsDbThreshold) {
        lowSnrSpeechFrames++;
      }
    }

    final speechFrameRatio = activeSpeechFrames / analyzedFrames;
    final lowSnrRatio = lowSnrSpeechFrames / analyzedFrames;

    final VoiceActivityStatus status;
    if (peakRmsDb <= silenceRmsDbThreshold) {
      status = VoiceActivityStatus.noSpeech;
    } else if (analyzedFrames < 5) {
      status = VoiceActivityStatus.uncertain;
    } else if (speechFrameRatio >= minSpeechFrameRatio && peakRmsDb > minPeakRmsDb) {
      status = VoiceActivityStatus.speechDetected;
    } else if (speechFrameRatio > 0.05 || lowSnrRatio >= 0.10) {
      status = VoiceActivityStatus.uncertain;
    } else {
      status = VoiceActivityStatus.noSpeech;
    }

    return VoiceActivityResult(
      status: status,
      speechFrameRatio: speechFrameRatio,
      peakRmsDb: peakRmsDb,
      meanRmsDb: meanRmsDb,
      analyzedFrames: analyzedFrames,
      timestamp: timestamp,
    );
  }
}
