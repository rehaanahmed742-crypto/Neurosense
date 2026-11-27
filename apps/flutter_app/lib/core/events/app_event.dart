import 'package:flutter/foundation.dart';

/// Unified typed event connecting NeuroSense X modules locally.
/// Never fabricated; uncertain predictions and user confirmations are explicit.
@immutable
class AppEvent {
  const AppEvent({
    required this.id,
    required this.sourceModule,
    required this.timestamp,
    required this.eventType,
    required this.summary,
    this.modelVersion,
    this.label,
    this.confidence,
    this.uncertain = false,
    this.userConfirmed = false,
    this.metadata = const {},
  });

  final String id;
  final String sourceModule;
  final DateTime timestamp;
  final String eventType;
  final String summary;
  final String? modelVersion;
  final String? label;
  final double? confidence;
  final bool uncertain;
  final bool userConfirmed;
  final Map<String, Object?> metadata;

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceModule': sourceModule,
        'timestamp': timestamp.toIso8601String(),
        'eventType': eventType,
        'summary': summary,
        'modelVersion': modelVersion,
        'label': label,
        'confidence': confidence,
        'uncertain': uncertain,
        'userConfirmed': userConfirmed,
        'metadata': metadata,
      };
}
