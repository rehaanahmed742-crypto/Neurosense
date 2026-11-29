import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:onnxruntime/onnxruntime.dart';

/// One frame of MediaPipe landmarks in the layout Ishara's feature extractor
/// expects: pose 33x(x,y,z,visibility), hands 21x(x,y,z) and presence flags.
@immutable
class IsharaFrame {
  const IsharaFrame({
    required this.pose,
    required this.left,
    required this.right,
    required this.mask,
  });

  final Float32List pose;
  final Float32List left;
  final Float32List right;
  final Float32List mask;
}

@immutable
class IsharaWordPrediction {
  const IsharaWordPrediction(this.word, this.confidence);
  final String word;
  final double confidence;
}

/// On-device ISL word recognition with the MIT-licensed Ishara model
/// (github.com/pajiala99/ishara). The 315-word Transformer runs through
/// onnxruntime via dart:ffi; landmarks come from GestureMind's existing
/// MediaPipe HandLandmarker + PoseLandmarker sessions. No video leaves the
/// device. Recognises ISOLATED words, not full sentences.
class IsharaWordService {
  static const int seqLen = 64;
  static const int baseFeatures = 239;
  static const int totalFeatures = baseFeatures * 2;
  static const String modelAsset = 'assets/ishara/isl_transformer.onnx';
  static const String metaAsset = 'assets/ishara/isl_meta.json';
  static const List<int> poseIndices = [0, 11, 12, 13, 14, 15, 16, 23, 24];

  OrtSession? _session;
  List<String> _classes = const [];
  bool _aspectCorrect = true;
  bool _loading = false;

  bool get isLoaded => _session != null;
  List<String> get classes => List.unmodifiable(_classes);

  Future<void> load() async {
    if (_session != null || _loading) return;
    _loading = true;
    try {
      OrtEnv.instance.init();
      final metaText = await rootBundle.loadString(metaAsset);
      final meta = jsonDecode(metaText) as Map<String, dynamic>;
      _classes = (meta['classes'] as List<dynamic>? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false);
      _aspectCorrect = meta['aspect_correct'] as bool? ?? true;
      final asset = await rootBundle.load(modelAsset);
      final bytes = asset.buffer.asUint8List(
        asset.offsetInBytes,
        asset.lengthInBytes,
      );
      _session = OrtSession.fromBuffer(bytes, OrtSessionOptions());
    } finally {
      _loading = false;
    }
  }

  /// Raw landmark frames -> 64 x 478 float tensor, matching Ishara's
  /// `features.py` / `web/isl.js` (shoulder-normalised, aspect-corrected,
  /// resampled, then frame-to-frame velocities appended).
  Float32List buildInput(List<IsharaFrame> frames, double aspect) {
    final count = frames.length;
    if (count == 0) return Float32List(seqLen * totalFeatures);
    final base = Float32List(count * baseFeatures);
    final useAspect = _aspectCorrect && aspect != 0 && aspect.isFinite;
    for (var t = 0; t < count; t++) {
      final frame = frames[t];
      final pose = Float32List.fromList(frame.pose);
      final left = Float32List.fromList(frame.left);
      final right = Float32List.fromList(frame.right);
      if (useAspect) {
        for (var i = 0; i < 33; i++) pose[i * 4] *= aspect;
        for (final hand in [left, right]) {
          for (var j = 0; j < 21; j++) {
            hand[j * 3] *= aspect;
            hand[j * 3 + 2] *= aspect;
          }
        }
      }
      final lsx = pose[11 * 4], lsy = pose[11 * 4 + 1];
      final rsx = pose[12 * 4], rsy = pose[12 * 4 + 1];
      var ox = ((lsx + rsx) / 2).toDouble();
      var oy = ((lsy + rsy) / 2).toDouble();
      var scale = _hypot(lsx - rsx, lsy - rsy);
      if (scale < 1e-3) scale = 1.0;

      var k = t * baseFeatures;
      for (final idx in poseIndices) {
        base[k++] = (pose[idx * 4] - ox) / scale;
        base[k++] = (pose[idx * 4 + 1] - oy) / scale;
        base[k++] = pose[idx * 4 + 3]; // visibility
      }
      final hands = [
        (hand: left, visible: frame.mask[0]),
        (hand: right, visible: frame.mask[1]),
      ];
      for (final entry in hands) {
        final hand = entry.hand, visible = entry.visible;
        for (var j = 0; j < 21; j++) {
          base[k++] = ((hand[j * 3] - ox) / scale) * visible;
          base[k++] = ((hand[j * 3 + 1] - oy) / scale) * visible;
        }
      }
      for (final entry in hands) {
        final hand = entry.hand, visible = entry.visible;
        final wx = hand[0], wy = hand[1], wz = hand[2];
        var handScale = _hypot(hand[27] - wx, hand[28] - wy);
        if (handScale < 1e-3) handScale = 1.0;
        for (var j = 0; j < 21; j++) {
          base[k++] = ((hand[j * 3] - wx) / handScale) * visible;
          base[k++] = ((hand[j * 3 + 1] - wy) / handScale) * visible;
          base[k++] = ((hand[j * 3 + 2] - wz) / handScale) * visible;
        }
      }
      base[k++] = frame.mask[0];
      base[k++] = frame.mask[1];
    }
    for (var i = 0; i < base.length; i++) {
      if (!base[i].isFinite) base[i] = 0.0;
    }
    return _withDeltas(_resample(base, count, baseFeatures), seqLen, baseFeatures);
  }

  Future<List<IsharaWordPrediction>> predict(
    List<IsharaFrame> frames, {
    double aspect = 1.0,
    int topK = 5,
  }) async {
    if (_classes.isEmpty) await load();
    final session = _session;
    if (session == null) throw StateError('Ishara model is not available');
    final input = buildInput(frames, aspect);
    final tensor = OrtValueTensor.createTensorWithDataList(
      input,
      [1, seqLen, totalFeatures],
    );
    final runOptions = OrtRunOptions();
    try {
      final outputs = await session.runAsync(runOptions, {'features': tensor});
      final values = outputs?.first?.value;
      if (values is! List) {
        throw StateError('Ishara model returned no probabilities');
      }
      final probs = values.map((v) => (v as num).toDouble()).toList();
      final ranked = <IsharaWordPrediction>[];
      for (var i = 0; i < probs.length && i < _classes.length; i++) {
        ranked.add(IsharaWordPrediction(
          _classes[i].replaceAll('_', ' '),
          probs[i],
        ));
      }
      ranked.sort((a, b) => b.confidence.compareTo(a.confidence));
      return ranked.take(topK).toList(growable: false);
    } finally {
      tensor.release();
      runOptions.release();
    }
  }

  void dispose() {
    _session?.release();
    _session = null;
  }

  static double _hypot(double x, double y) {
    final ax = x.abs(), ay = y.abs();
    if (ax > ay) {
      final r = ay / ax;
      return ax * _sqrt(1 + r * r);
    }
    if (ay == 0) return 0;
    final r = ax / ay;
    return ay * _sqrt(1 + r * r);
  }

  static double _sqrt(double x) {
    var guess = x / 2 + 1;
    for (var i = 0; i < 12; i++) guess = (guess + x / guess) / 2;
    return guess;
  }

  /// Linear interpolation to `length` frames (np.linspace with last = 1).
  static Float32List _resample(
    Float32List sequence,
    int frames,
    int channels, {
    int length = seqLen,
  }) {
    if (frames == length) return Float32List.fromList(sequence);
    final out = Float32List(length * channels);
    if (frames == 1) {
      for (var i = 0; i < length; i++) {
        for (var c = 0; c < channels; c++) out[i * channels + c] = sequence[c];
      }
      return out;
    }
    final stepIn = 1.0 / (frames - 1);
    for (var i = 0; i < length; i++) {
      final x = i == length - 1 ? 1.0 : i * (1.0 / (length - 1));
      var j = 0;
      while (j < frames - 2 && (j + 1) * stepIn <= x) j++;
      final x0 = j * stepIn;
      final x1 = j == frames - 1 ? 1.0 : (j + 1) * stepIn;
      final row = i * channels;
      for (var c = 0; c < channels; c++) {
        if (x1 == x0) {
          out[row + c] = sequence[j * channels + c];
        } else {
          final y0 = sequence[j * channels + c];
          final y1 = sequence[(j + 1) * channels + c];
          out[row + c] = y0 + (y1 - y0) * ((x - x0) / (x1 - x0));
        }
      }
    }
    return out;
  }

  static Float32List _withDeltas(
    Float32List sequence,
    int frames,
    int channels,
  ) {
    final out = Float32List(frames * channels * 2);
    for (var t = 0; t < frames; t++) {
      for (var c = 0; c < channels; c++) {
        final value = sequence[t * channels + c];
        out[t * 2 * channels + c] = value;
        out[t * 2 * channels + channels + c] =
            t == 0 ? 0.0 : value - sequence[(t - 1) * channels + c];
      }
    }
    return out;
  }
}
