import 'dart:math' as math;
import 'dart:typed_data';

class AudioFeatureException implements Exception {
  const AudioFeatureException(this.message);
  final String message;

  @override
  String toString() => 'AudioFeatureException: $message';
}

class _WavData {
  const _WavData({required this.rate, required this.samples});
  final int rate;
  final Float64List samples;
}

_WavData _parseWav(Uint8List bytes) {
  final view = ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes);
  if (bytes.length < 44) throw const AudioFeatureException('WAV file is too short');
  String tag(int offset) => String.fromCharCodes(bytes.sublist(offset, offset + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const AudioFeatureException('not a RIFF/WAVE file');
  }

  int offset = 12;
  int audioFormat = 0;
  int rate = 0;
  int channels = 0;
  int bits = 0;
  int dataOffset = -1;
  int dataLength = 0;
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
    throw const AudioFeatureException('unsupported WAV format (need mono 16-bit PCM)');
  }
  if (channels != 1) {
    throw const AudioFeatureException('only mono WAV files are supported');
  }
  if (dataLength < 0 || dataOffset + dataLength > bytes.length) {
    throw const AudioFeatureException('truncated WAV data chunk');
  }
  final count = dataLength ~/ 2;
  final samples = Float64List(count);
  for (var i = 0; i < count; i++) {
    samples[i] = view.getInt16(dataOffset + i * 2, Endian.little) / 32768.0;
  }
  return _WavData(rate: rate, samples: samples);
}

/// In-place radix-2 Cooley-Tukey FFT.
void _fft(List<double> re, List<double> im) {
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

/// Matches the Python trainer: mean and standard deviation of 13 MFCCs.
List<double> wavBytesToFeatures(
  Uint8List bytes, {
  int nMels = 40,
  int nMfcc = 14,
}) {
  final wav = _parseWav(bytes);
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
    _fft(re, im);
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
    final variance = values.fold<double>(0, (sum, value) => sum + (value - mean) * (value - mean)) / values.length;
    result.add(math.sqrt(variance));
  }
  if (result.length != 26 || result.any((value) => !value.isFinite)) {
    throw const AudioFeatureException('invalid feature vector');
  }
  return result;
}
