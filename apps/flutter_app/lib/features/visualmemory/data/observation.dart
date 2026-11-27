/// A user-approved observation. Locations are always potentially outdated.
class Observation {
  const Observation({
    required this.id,
    required this.objectName,
    required this.relativePosition,
    required this.confidence,
    required this.createdAt,
    this.note,
    this.category = 'General',
    this.sourceModule = 'visualmemory',
    this.provenance = 'user_entered',
  });

  final String id;
  final String objectName;
  final String relativePosition;
  final double confidence;
  final DateTime createdAt;
  final String? note;
  final String category;

  /// visualmemory | mindpicture | gesturemind | biosense
  final String sourceModule;

  /// user_entered | ai_generated | user_confirmed
  final String provenance;

  static const Object _sentinel = Object();

  /// True when the observation is older than the chosen staleness window.
  bool isStale({Duration maxAge = const Duration(hours: 6)}) =>
      DateTime.now().difference(createdAt) > maxAge;

  String get provenanceLabel => switch (provenance) {
        'ai_generated' => 'AI detected',
        'user_confirmed' => 'Confirmed AI',
        _ => 'User entered',
      };

  Observation copyWith({
    String? id,
    String? objectName,
    String? relativePosition,
    double? confidence,
    DateTime? createdAt,
    Object? note = _sentinel,
    String? category,
    String? sourceModule,
    String? provenance,
  }) {
    return Observation(
      id: id ?? this.id,
      objectName: objectName ?? this.objectName,
      relativePosition: relativePosition ?? this.relativePosition,
      confidence: confidence ?? this.confidence,
      createdAt: createdAt ?? this.createdAt,
      note: identical(note, _sentinel) ? this.note : note as String?,
      category: category ?? this.category,
      sourceModule: sourceModule ?? this.sourceModule,
      provenance: provenance ?? this.provenance,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'objectName': objectName,
        'relativePosition': relativePosition,
        'confidence': confidence,
        'createdAt': createdAt.toIso8601String(),
        'note': note,
        'category': category,
        'sourceModule': sourceModule,
        'provenance': provenance,
      };

  factory Observation.fromJson(Map<String, dynamic> json) => Observation(
        id: json['id'] as String? ?? '',
        objectName: json['objectName'] as String? ?? '',
        relativePosition: json['relativePosition'] as String? ?? '',
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
        note: json['note'] as String?,
        category: json['category'] as String? ?? 'General',
        sourceModule: json['sourceModule'] as String? ?? 'visualmemory',
        provenance: json['provenance'] as String? ?? 'user_entered',
      );
}
