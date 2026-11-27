/// A user-approved observation. Locations are always potentially outdated.
class Observation {
  const Observation({
    required this.id,
    required this.objectName,
    required this.relativePosition,
    required this.confidence,
    required this.createdAt,
    this.note,
  });

  final String id;
  final String objectName;
  final String relativePosition;
  final double confidence;
  final DateTime createdAt;
  final String? note;

  static const Object _sentinel = Object();

  /// True when the observation is older than the chosen staleness window.
  bool isStale({Duration maxAge = const Duration(hours: 6)}) =>
      DateTime.now().difference(createdAt) > maxAge;

  Observation copyWith({
    String? id,
    String? objectName,
    String? relativePosition,
    double? confidence,
    DateTime? createdAt,
    Object? note = _sentinel,
  }) {
    return Observation(
      id: id ?? this.id,
      objectName: objectName ?? this.objectName,
      relativePosition: relativePosition ?? this.relativePosition,
      confidence: confidence ?? this.confidence,
      createdAt: createdAt ?? this.createdAt,
      note: identical(note, _sentinel) ? this.note : note as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'objectName': objectName,
        'relativePosition': relativePosition,
        'confidence': confidence,
        'createdAt': createdAt.toIso8601String(),
        'note': note,
      };

  factory Observation.fromJson(Map<String, dynamic> json) => Observation(
        id: json['id'] as String? ?? '',
        objectName: json['objectName'] as String? ?? '',
        relativePosition: json['relativePosition'] as String? ?? '',
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
        note: json['note'] as String?,
      );
}
