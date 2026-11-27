import 'dart:math' as math;

import 'manifest_model.dart';

/// Result of a gesture prediction, including the unknown-state handling.
class GesturePrediction {
  const GesturePrediction({
    required this.label,
    required this.confidence,
    required this.probabilities,
    required this.unknown,
    required this.labels,
    required this.threshold,
    this.isNegativeClass = false,
  });

  /// Predicted class, or 'unknown' when confidence is below [threshold] or
  /// the winning label is in [negativeLabels].
  final String label;

  /// Probability of the highest class (not necessarily the reported label).
  final double confidence;

  final List<double> probabilities;
  final bool unknown;
  final List<String> labels;
  final double threshold;

  /// True when the highest-scoring class is an explicit negative class
  /// (such as `'no_gesture'`) rather than an active target gesture.
  final bool isNegativeClass;

  Map<String, double> get scores => {
        for (var i = 0; i < labels.length; i++) labels[i]: probabilities[i],
      };
}

/// Dart-native MLP inference for the shared model format.
///
/// Normalization is applied exactly once here — callers must pass raw
/// landmark coordinates with no pre-normalization.
class MlpEngine {
  const MlpEngine(this.model);

  final ManifestModel model;

  /// Runs the forward pass. Output order matches [ManifestModel.labels].
  List<double> predict(List<double> features) {
    if (features.length != model.inputSize) {
      throw ManifestFormatException(
        'expected ${model.inputSize} features, got ${features.length}',
      );
    }
    for (final value in features) {
      if (!value.isFinite) {
        throw const ManifestFormatException('feature vector contains NaN or infinity');
      }
    }

    // Normalize once, using the statistics fitted on the training split.
    final normalized = List<double>.filled(features.length, 0.0);
    if (model.mean.isEmpty) {
      for (var i = 0; i < features.length; i++) {
        normalized[i] = features[i];
      }
    } else {
      for (var i = 0; i < features.length; i++) {
        normalized[i] = (features[i] - model.mean[i]) / model.standardDeviation[i];
      }
    }

    var current = normalized;
    for (final layer in model.layers) {
      final z = <double>[for (var j = 0; j < layer.units; j++) layer.biases[j]];
      for (var i = 0; i < current.length; i++) {
        final out = current[i];
        final row = layer.weights[i];
        for (var j = 0; j < layer.units; j++) {
          z[j] += out * row[j];
        }
      }
      current = _applyActivation(layer.activation, z);
    }
    return current;
  }

  List<double> _applyActivation(String activation, List<double> z) {
    switch (activation) {
      case 'relu':
        return [for (final value in z) value > 0 ? value : 0.0];
      case 'sigmoid':
        return [for (final value in z) 1.0 / (1.0 + math.exp(-value))];
      case 'tanh':
        // dart:math has no tanh; compute it stably.
        return [
          for (final value in z)
            value >= 20
                ? 1.0
                : value <= -20
                    ? -1.0
                    : (math.exp(2 * value) - 1) / (math.exp(2 * value) + 1),
        ];
      case 'linear':
        return List<double>.of(z);
      case 'softmax':
        return _softmax(z);
    }
    throw ManifestFormatException('unsupported activation: $activation');
  }

  /// Numerically stable softmax.
  List<double> _softmax(List<double> z) {
    var maxValue = z.first;
    for (final value in z) {
      if (value > maxValue) maxValue = value;
    }
    var total = 0.0;
    final exps = <double>[for (final value in z) math.exp(value - maxValue)];
    for (final value in exps) {
      total += value;
    }
    return [for (final value in exps) value / total];
  }

  /// Full prediction with unknown-state handling.
  ///
  /// Any label in [negativeLabels] (for example `'no_gesture'`) is treated as
  /// an explicit no-active-gesture / unknown state regardless of confidence.
  GesturePrediction classify(
    List<double> features, {
    double threshold = 0.6,
    Set<String> negativeLabels = const {},
  }) {
    if (!threshold.isFinite || threshold <= 0.0 || threshold >= 1.0) {
      throw ArgumentError.value(threshold, 'threshold', 'must be in (0, 1)');
    }
    final probabilities = predict(features);
    var best = 0;
    for (var i = 1; i < probabilities.length; i++) {
      if (probabilities[i] > probabilities[best]) best = i;
    }
    final confidence = probabilities[best];
    final topLabel = model.labels[best];
    final isNegative = negativeLabels.contains(topLabel);
    final unknown = isNegative || confidence < threshold;
    return GesturePrediction(
      label: unknown ? 'unknown' : topLabel,
      confidence: confidence,
      probabilities: probabilities,
      unknown: unknown,
      labels: model.labels,
      threshold: threshold,
      isNegativeClass: isNegative,
    );
  }
}
