import 'dart:convert';

/// Errors for malformed model manifests and invalid inference inputs.
class ManifestFormatException extends FormatException {
  const ManifestFormatException(super.message);
}

class DenseLayer {
  const DenseLayer({
    required this.units,
    required this.activation,
    required this.weights,
    required this.biases,
  });

  final int units;
  final String activation;

  /// weights[input][unit] — the shared model format convention.
  final List<List<double>> weights;
  final List<double> biases;
}

/// Parsed, validated representation of the shared versioned JSON model format.
class ManifestModel {
  const ManifestModel({
    required this.name,
    required this.modelVersion,
    required this.inputSize,
    required this.layers,
    required this.labels,
    required this.mean,
    required this.standardDeviation,
    required this.outputActivation,
    required this.metrics,
  });

  final String name;
  final String modelVersion;
  final int inputSize;
  final List<DenseLayer> layers;
  final List<String> labels;
  final List<double> mean;
  final List<double> standardDeviation;
  final String outputActivation;
  final Map<String, dynamic> metrics;
}

List<double> _expectDoubles(Object? value, String what) {
  if (value is! List) {
    throw ManifestFormatException('$what must be an array');
  }
  return [for (final item in value) _asDouble(item, what)];
}

double _asDouble(Object? value, String what) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  }
  throw ManifestFormatException('$what contains a non-numeric value: $value');
}

Matrix _expectMatrix(Object? value, String what) {
  if (value is! List) {
    throw ManifestFormatException('$what must be an array of arrays');
  }
  final matrix = <List<double>>[];
  for (final row in value) {
    matrix.add(_expectDoubles(row, '$what row'));
  }
  if (matrix.isEmpty) {
    throw ManifestFormatException('$what must not be empty');
  }
  final width = matrix.first.length;
  if (width == 0) {
    throw ManifestFormatException('$what rows must not be empty');
  }
  for (final row in matrix) {
    if (row.length != width) {
      throw ManifestFormatException('$what rows have inconsistent lengths');
    }
  }
  return matrix;
}

typedef Matrix = List<List<double>>;

/// Parses and validates the shared JSON model format into [ManifestModel].
ManifestModel parseManifest(Object? json) {
  if (json is! Map) {
    throw const ManifestFormatException('model root must be an object');
  }
  final root = Map<String, dynamic>.from(json);

  if (root['format_version'] != 1) {
    throw ManifestFormatException(
      'unsupported format_version: ${root['format_version']} (expected 1)',
    );
  }
  final input = root['input'];
  if (input is! Map) {
    throw const ManifestFormatException('input must be an object');
  }
  final inputMap = Map<String, dynamic>.from(input);
  final inputSize = inputMap['size'];
  if (inputSize is! num || inputSize <= 0) {
    throw const ManifestFormatException('input.size must be a positive number');
  }
  final normalization = inputMap['normalization'];
  List<double> mean = const [];
  List<double> std = const [];
  if (normalization is Map) {
    final normMap = Map<String, dynamic>.from(normalization);
    mean = _expectDoubles(normMap['mean'], 'normalization.mean');
    std = _expectDoubles(normMap['std'], 'normalization.std');
    if (mean.length != inputSize || std.length != inputSize) {
      throw const ManifestFormatException(
        'normalization mean/std length must equal input.size',
      );
    }
    for (final value in std) {
      if (value == 0) {
        throw const ManifestFormatException('normalization.std contains a zero');
      }
    }
  }

  final rawLayers = root['layers'];
  if (rawLayers is! List || rawLayers.isEmpty) {
    throw const ManifestFormatException('layers must be a non-empty array');
  }
  final layers = <DenseLayer>[];
  var previousSize = inputSize.toInt();
  for (final raw in rawLayers) {
    if (raw is! Map) {
      throw const ManifestFormatException('each layer must be an object');
    }
    final layer = Map<String, dynamic>.from(raw);
    if (layer['type'] != 'dense') {
      throw ManifestFormatException(
        'unsupported layer type: ${layer['type']}',
      );
    }
    final units = layer['units'];
    if (units is! num || units <= 0) {
      throw const ManifestFormatException('layer units must be positive');
    }
    if (layer['activation'] is! String) {
      throw const ManifestFormatException('layer activation must be a string');
    }
    final weights = _expectMatrix(layer['weights'], 'layer weights');
    if (weights.length != previousSize) {
      throw ManifestFormatException(
        'layer weights must have $previousSize rows, got ${weights.length}',
      );
    }
    if (weights.first.length != units.toInt()) {
      throw ManifestFormatException(
        'layer weights must have $units columns per row',
      );
    }
    final biases = _expectDoubles(layer['biases'], 'layer biases');
    if (biases.length != units.toInt()) {
      throw ManifestFormatException(
        'layer biases must have $units entries',
      );
    }
    final activation = layer['activation'] as String;
    const supported = {'relu', 'sigmoid', 'tanh', 'linear', 'softmax'};
    if (!supported.contains(activation)) {
      throw ManifestFormatException('unsupported activation: $activation');
    }
    layers.add(
      DenseLayer(
        units: units.toInt(),
        activation: activation,
        weights: weights,
        biases: biases,
      ),
    );
    previousSize = units.toInt();
  }

  final output = root['output'];
  if (output is! Map) {
    throw const ManifestFormatException('output must be an object');
  }
  final outputMap = Map<String, dynamic>.from(output);
  final rawLabels = outputMap['labels'];
  if (rawLabels is! List || rawLabels.isEmpty) {
    throw const ManifestFormatException('output.labels must be a non-empty array');
  }
  final labelList = <String>[for (final raw in rawLabels) raw.toString()];
  if (labelList.length != previousSize) {
    throw ManifestFormatException(
      'output.labels length (${labelList.length}) must equal final layer units ($previousSize)',
    );
  }

  return ManifestModel(
    name: root['name']?.toString() ?? 'unknown',
    modelVersion: root['model_version']?.toString() ?? 'unknown',
    inputSize: inputSize.toInt(),
    layers: layers,
    labels: labelList,
    mean: mean,
    standardDeviation: std,
    outputActivation: (outputMap['activation'] as String?) ?? layers.last.activation,
    metrics: (root['metrics'] is Map)
        ? Map<String, dynamic>.from(root['metrics'] as Map)
        : const {},
  );
}

/// Parse a manifest from a raw JSON string.
ManifestModel parseManifestString(String source) =>
    parseManifest(jsonDecode(source));
