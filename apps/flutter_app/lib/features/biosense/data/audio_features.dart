import 'dart:math' as math;
import 'dart:typed_data';

/// Exception thrown when WAV parsing or audio feature extraction fails.
class AudioFeatureException implements Exception {
  const AudioFeatureException(this.message);
  final String message;

  @override
  String toString() => 'AudioFeatureException: $message';
}

/// Decoded 16-bit PCM audio normalized to mono floating-point samples in [-1, 1].
class WavAudioData {
  const WavAudioData({
    required this.rate,
    required this.channels,
    required this.samples,
  });

  /// Sample rate in Hz (for example 44100 or 16000).
  final int rate;

  /// Original channel count declared in the WAV `fmt ` header (1 or 2).
  final int channels;

  /// Mono-normalized samples in [-1.0, 1.0]. Stereo inputs are averaged.
  final Float64List samples;

  Duration get duration => rate <= 0
      ? Duration.zero
      : Duration(
          microseconds: (samples.length * Duration.microsecondsPerSecond / rate).round(),
        );
}

/// Signal-quality diagnostics computed from decoded [WavAudioData].
class AudioInputDiagnostics {
  const AudioInputDiagnostics({
    required this.sampleRate,
    required this.channels,
    required this.duration,
    required this.rmsLevel,
    required this.rmsDb,
    required this.peakAmplitude,
    required this.clippedSampleRatio,
    required this.isNearSilence,
    required this.isClipped,
  });

  final int sampleRate;
  final int channels;
  final Duration duration;
  final double rmsLevel;
  final double rmsDb;
  final double peakAmplitude;
  final double clippedSampleRatio;
  final bool isNearSilence;
  final bool isClipped;
}

/// Single-pass output bundling parsed WAV data, diagnostics, and 26 MFCC features.
class AudioFeaturesAndDiagnostics {
  const AudioFeaturesAndDiagnostics({
    required this.wav,
    required this.features,
    required this.diagnostics,
  });

  final WavAudioData wav;
  final List<double> features;
  final AudioInputDiagnostics diagnostics;
}

/// Parses and validates a 16-bit PCM RIFF/WAVE payload (mono or stereo).
///
/// Stereo inputs (`channels == 2`) are cleanly downmixed to mono by averaging
/// left and right channels so OEM Android microphones delivering stereo PCM
/// work without failing. Channels > 2 and non-16-bit/non-PCM formats are rejected.
WavAudioData parseWavAudio(Uint8List bytes) {
  final view = ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes);
  if (bytes.length < 44) {
    throw const AudioFeatureException('WAV file is too short');
  }
  String tag(int offset) => String.fromCharCodes(bytes.sublist(offset, offset + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const AudioFeatureException('not a RIFF/WAVE file');
  }

  var offset = 12;
  var audioFormat = 0;
  var rate = 0;
  var channels = 0;
  var bits = 0;
  var dataOffset = -1;
  var dataLength = 0;
  while (offset + 8 <= bytes.length) {
    final id = tag(offset);
    final length = view.getUint32(offset + 4, Endian.little);
    final body = offset + 8;
    if (id == 'fmt ') {
      if (length < 16 || length > bytes.length - body) {
        throw const AudioFeatureException('bad fmt chunk');
      }
      audioFormat = view.getUint16(body, Endian.little);
      channels = view.getUint16(body + 2, Endian.little);
      rate = view.getUint32(body + 4, Endian.little);
      bits = view.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      if (length > bytes.length - body) {
        throw const AudioFeatureException('truncated WAV data chunk');
      }
      dataOffset = body;
      dataLength = length;
    }
    if (length > bytes.length - body) break;
    offset = body + length + (length.isOdd ? 1 : 0);
  }
  if (audioFormat != 1 || rate <= 0 || channels <= 0 || bits != 16 || dataOffset < 0) {
    throw const AudioFeatureException('unsupported WAV format (need mono or stereo 16-bit PCM)');
  }
  if (channels > 2) {
    throw AudioFeatureException(
      'only mono or stereo WAV files are supported (got $channels channels)',
    );
  }
  if (dataLength < 0 || dataOffset + dataLength > bytes.length) {
    throw const AudioFeatureException('truncated WAV data chunk');
  }

  final bytesPerFrame = channels * 2;
  final frameCount = dataLength ~/ bytesPerFrame;
  final samples = Float64List(frameCount);
  if (channels == 1) {
    for (var i = 0; i < frameCount; i++) {
      samples[i] = view.getInt16(dataOffset + i * 2, Endian.little) / 32768.0;
    }
  } else {
    for (var i = 0; i < frameCount; i++) {
      final base = dataOffset + i * 4;
      final left = view.getInt16(base, Endian.little) / 32768.0;
      final right = view.getInt16(base + 2, Endian.little) / 32768.0;
      samples[i] = 0.5 * (left + right);
    }
  }
  return WavAudioData(rate: rate, channels: channels, samples: samples);
}

/// Computes signal-quality diagnostics (RMS, dBFS, peak, clipping, silence) from [wav].
AudioInputDiagnostics analyzeAudioDiagnostics(WavAudioData wav) {
  final samples = wav.samples;
  if (samples.isEmpty) {
    return AudioInputDiagnostics(
      sampleRate: wav.rate,
      channels: wav.channels,
      duration: wav.duration,
      rmsLevel: 0.0,
      rmsDb: -120.0,
      peakAmplitude: 0.0,
      clippedSampleRatio: 0.0,
      isNearSilence: true,
      isClipped: false,
    );
  }

  var sumSquares = 0.0;
  var peak = 0.0;
  var clippedCount = 0;
  const clippingThreshold = 0.999;
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    final absVal = s.abs();
    sumSquares += s * s;
    if (absVal > peak) {
      peak = absVal;
    }
    if (absVal >= clippingThreshold) {
      clippedCount++;
    }
  }

  final rms = math.sqrt(sumSquares / samples.length);
  final rmsDb = 20.0 * math.log(math.max(rms, 1e-6)) / math.ln10;
  final clippedRatio = clippedCount / samples.length;
  return AudioInputDiagnostics(
    sampleRate: wav.rate,
    channels: wav.channels,
    duration: wav.duration,
    rmsLevel: rms,
    rmsDb: rmsDb,
    peakAmplitude: peak,
    clippedSampleRatio: clippedRatio,
    isNearSilence: rmsDb < -55.0,
    isClipped: clippedRatio > 0.01,
  );
}

/// In-place radix-2 Cooley-Tukey FFT.
void computeFft(List<double> re, List<double> im) {
  final n = re.length;
  if (n == 0 || (n & (n - 1)) != 0) {
    throw AudioFeatureException('FFT length must be a power of two, got $n');
  }
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    while ((j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (var length = 2; length <= n; length <<= 1) {
    final angle = -2 * math.pi / length;
    final wlenRe = math.cos(angle);
    final wlenIm = math.sin(angle);
    final half = length >> 1;
    for (var i = 0; i < n; i += length) {
      var wr = 1.0;
      var wi = 0.0;
      for (var j = 0; j < half; j++) {
        final u = i + j;
        final v = u + half;
        final tr = wr * re[v] - wi * im[v];
        final ti = wr * im[v] + wi * re[v];
        re[v] = re[u] - tr;
        im[v] = im[u] - ti;
        re[u] += tr;
        im[u] += ti;
        final nextWr = wr * wlenRe - wi * wlenIm;
        wi = wr * wlenIm + wi * wlenRe;
        wr = nextWr;
      }
    }
  }
}

double _hzToMel(double hz) => 2595.0 * math.log(1.0 + hz / 700.0) / math.ln10;
double _melToHz(double mel) => 700.0 * (math.pow(10.0, mel / 2595.0) - 1.0);

List<List<double>> _melFilterbank(int rate, int nfft, int nMels) {
  final nFreqs = 1 + nfft ~/ 2;
  final high = _hzToMel(rate / 2.0);
  final points = List<double>.generate(nMels + 2, (i) => high * i / (nMels + 1));
  final bins = points.map((m) => (_melToHz(m) * nfft / rate).floor()).toList();
  final bank = List.generate(nMels, (_) => List<double>.filled(nFreqs, 0.0));
  for (var m = 0; m < nMels; m++) {
    final left = math.min(bins[m], nFreqs - 2);
    final center = math.min(math.max(bins[m + 1], left + 1), nFreqs - 1);
    final right = math.min(math.max(bins[m + 2], center + 1), nFreqs);
    for (var k = math.max(0, left); k < math.min(nFreqs, center); k++) {
      bank[m][k] = (k - left) / (center - left);
    }
    for (var k = math.max(0, center); k < math.min(nFreqs, right); k++) {
      bank[m][k] = (right - k) / (right - center);
    }
  }
  return bank;
}

/// Extracts the 26-element MFCC summary vector (13 means + 13 stds) from [wav].
///
/// Matches the Python trainer's framing, Hamming window, mel filterbank, and DCT.
List<double> extractMfccFeatures(
  WavAudioData wav, {
  int nMels = 40,
  int nMfcc = 14,
}) {
  final samples = wav.samples;
  if (samples.length < 256) throw const AudioFeatureException('audio is too short');
  final frameSize = (wav.rate * 0.025).round();
  final hop = math.max(1, (wav.rate * 0.010).round());
  if (samples.length <= frameSize) {
    throw const AudioFeatureException('audio is too short for framing');
  }
  final nfft = 1 << ((math.log(frameSize - 1) / math.ln2).floor() + 1);
  final bank = _melFilterbank(wav.rate, nfft, nMels);
  final window = List<double>.generate(
    frameSize,
    (i) => 0.54 - 0.46 * math.cos(2 * math.pi * i / (frameSize - 1)),
  );
  final dct = List.generate(
    nMfcc,
    (i) => List<double>.generate(nMels, (j) => math.cos(math.pi * j * (i + 0.5) / nMels)),
  );

  final cepstra = <Float64List>[];
  for (var start = 0; start + frameSize < samples.length; start += hop) {
    final re = List<double>.filled(nfft, 0.0);
    for (var i = 0; i < frameSize; i++) {
      re[i] = samples[start + i] * window[i];
    }
    final im = List<double>.filled(nfft, 0.0);
    computeFft(re, im);
    final spectrum = List<double>.generate(nfft ~/ 2 + 1, (k) => re[k] * re[k] + im[k] * im[k]);
    final energies = List<double>.generate(nMels, (m) {
      var sum = 0.0;
      for (var k = 0; k < spectrum.length; k++) {
        sum += spectrum[k] * bank[m][k];
      }
      return math.log(math.max(sum, 1e-10));
    });
    cepstra.add(Float64List.fromList(
      dct.map((row) {
        var value = 0.0;
        for (var j = 0; j < nMels; j++) {
          value += row[j] * energies[j];
        }
        return value;
      }).toList(),
    ));
  }
  if (cepstra.length < 2) {
    throw const AudioFeatureException('not enough frames for statistics');
  }
  final result = <double>[];
  for (var coefficient = 1; coefficient <= 13; coefficient++) {
    final values = cepstra.map((row) => row[coefficient]).toList();
    final mean = values.reduce((a, b) => a + b) / values.length;
    result.add(mean);
  }
  for (var coefficient = 1; coefficient <= 13; coefficient++) {
    final values = cepstra.map((row) => row[coefficient]).toList();
    final mean = values.reduce((a, b) => a + b) / values.length;
    final variance =
        values.fold<double>(0, (sum, value) => sum + (value - mean) * (value - mean)) /
            values.length;
    result.add(math.sqrt(variance));
  }
  if (result.length != 26 || result.any((value) => !value.isFinite)) {
    throw const AudioFeatureException('invalid feature vector');
  }
  return result;
}

/// Matches the Python trainer: mean and standard deviation of 13 MFCCs.
List<double> wavBytesToFeatures(
  Uint8List bytes, {
  int nMels = 40,
  int nMfcc = 14,
}) {
  return extractMfccFeatures(
    parseWavAudio(bytes),
    nMels: nMels,
    nMfcc: nMfcc,
  );
}

/// Parses WAV bytes once and returns decoded audio, diagnostics, and 26 MFCC features.
///
/// Designed to run inside a single `compute()` isolate pass alongside VAD so WAV
/// bytes are never decoded twice.
AudioFeaturesAndDiagnostics wavBytesToFeaturesAndDiagnostics(
  Uint8List bytes, {
  int nMels = 40,
  int nMfcc = 14,
}) {
  final wav = parseWavAudio(bytes);
  final diagnostics = analyzeAudioDiagnostics(wav);
  final features = extractMfccFeatures(wav, nMels: nMels, nMfcc: nMfcc);
  return AudioFeaturesAndDiagnostics(
    wav: wav,
    features: features,
    diagnostics: diagnostics,
  );
}
