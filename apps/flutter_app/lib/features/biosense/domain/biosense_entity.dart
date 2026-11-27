import 'dart:math' as math;

/// Supported operating modes for BioSense 2.0.
enum BioSenseOperatingMode {
  liveVision('Live Vision'),
  audioScan('Audio Scan'),
  multimodal('Multimodal'),
  snapshot('Snapshot');

  const BioSenseOperatingMode(this.label);
  final String label;
}

/// High-level living-being category detected by BioSense.
enum BioSenseCategory { person, animal }

/// Coarse posture states supported only when a validated pose model is bundled.
enum BioSensePosture {
  standing('Standing'),
  sitting('Sitting'),
  other('Other'),
  unknown('Unavailable');

  const BioSensePosture(this.label);
  final String label;
}

/// Apparent movement status in image coordinates (camera motion not separated).
enum BioSenseMotionStatus {
  moving('Moving'),
  stationary('Stationary'),
  unknown('Unknown');

  const BioSenseMotionStatus(this.label);
  final String label;
}

/// Apparent horizontal direction in image coordinates.
enum BioSenseMotionDirection {
  left('Moving left'),
  right('Moving right'),
  stationary('Stationary'),
  unknown('Unknown');

  const BioSenseMotionDirection(this.label);
  final String label;
}

/// Track lifecycle state within the active session only.
enum BioSenseVisibilityStatus { visible, occluded, expired }

/// Verified COCO living-being classes supported by `assets/models/object_detector.tflite`.
abstract final class BioSenseVisualCatalog {
  static const String detectorModelVersion = 'efficientdet-lite0-fp32-v1';

  static const String personClass = 'person';

  /// Exact 10 COCO animal classes verified in `object_detector.tflite` (`labels.txt` 15–24).
  static const List<String> supportedAnimalClasses = [
    'bird',
    'cat',
    'dog',
    'horse',
    'sheep',
    'cow',
    'elephant',
    'bear',
    'zebra',
    'giraffe',
  ];

  static const Set<String> supportedAnimalSet = {
    'bird',
    'cat',
    'dog',
    'horse',
    'sheep',
    'cow',
    'elephant',
    'bear',
    'zebra',
    'giraffe',
  };

  /// Screen/media classes that may contain photos or video of people/animals.
  static const Set<String> screenContainerClasses = {
    'tv',
    'laptop',
    'cell phone',
  };

  static bool isLivingClass(String rawLabel) {
    final normalized = normalizeClass(rawLabel);
    return normalized == personClass || supportedAnimalSet.contains(normalized);
  }

  static BioSenseCategory? categoryForClass(String rawLabel) {
    final normalized = normalizeClass(rawLabel);
    if (normalized == personClass) return BioSenseCategory.person;
    if (supportedAnimalSet.contains(normalized)) return BioSenseCategory.animal;
    return null;
  }

  static String normalizeClass(String rawLabel) => rawLabel.trim().toLowerCase();
}

/// 2D bounding box in image pixel coordinates (never metric distance).
class BioSenseBox {
  const BioSenseBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => math.max(0.0, right - left);
  double get height => math.max(0.0, bottom - top);
  double get area => width * height;
  double get centerX => (left + right) / 2.0;
  double get centerY => (top + bottom) / 2.0;

  double iouWith(BioSenseBox other) {
    final interLeft = math.max(left, other.left);
    final interTop = math.max(top, other.top);
    final interRight = math.min(right, other.right);
    final interBottom = math.min(bottom, other.bottom);
    final interW = math.max(0.0, interRight - interLeft);
    final interH = math.max(0.0, interBottom - interTop);
    final interArea = interW * interH;
    final unionArea = area + other.area - interArea;
    if (unionArea <= 0.0) return 0.0;
    return interArea / unionArea;
  }

  /// Fraction of `this` box's area contained inside [container].
  double containmentRatioIn(BioSenseBox container) {
    if (area <= 0.0) return 0.0;
    final interLeft = math.max(left, container.left);
    final interTop = math.max(top, container.top);
    final interRight = math.min(right, container.right);
    final interBottom = math.min(bottom, container.bottom);
    final interW = math.max(0.0, interRight - interLeft);
    final interH = math.max(0.0, interBottom - interTop);
    return (interW * interH) / area;
  }

  /// Approximate horizontal image region: `'left'`, `'center'`, `'right'`, or `'unknown'`.
  String horizontalPosition(int imageWidth) {
    if (imageWidth <= 0) return 'unknown';
    if (centerX < imageWidth / 3.0) return 'left';
    if (centerX > imageWidth * 2.0 / 3.0) return 'right';
    return 'center';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BioSenseBox &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Typed, anonymous, session-local living-being entity tracked by BioSense 2.0.
class BioSenseEntity {
  const BioSenseEntity({
    required this.trackId,
    required this.category,
    required this.modelClass,
    required this.confidence,
    required this.boundingBox,
    required this.horizontalPosition,
    required this.firstDetectedAt,
    required this.lastDetectedAt,
    required this.visibilityStatus,
    required this.motionStatus,
    required this.motionDirection,
    required this.posture,
    required this.evidenceSource,
    required this.modelVersion,
    this.uncertaintyMetadata = const {},
    this.hitCount = 1,
    this.missedFrames = 0,
    this.partialVisibility = false,
    this.isConfirmed = true,
  });

  /// Anonymous session-local identifier (e.g. `Person #1`, `Dog #1`).
  final String trackId;
  final BioSenseCategory category;
  final String modelClass;
  final double confidence;
  final BioSenseBox boundingBox;
  final String horizontalPosition;
  final DateTime firstDetectedAt;
  final DateTime lastDetectedAt;
  final BioSenseVisibilityStatus visibilityStatus;
  final BioSenseMotionStatus motionStatus;
  final BioSenseMotionDirection motionDirection;
  final BioSensePosture posture;
  final String evidenceSource;
  final String modelVersion;
  final Map<String, Object?> uncertaintyMetadata;
  final int hitCount;
  final int missedFrames;
  final bool partialVisibility;
  final bool isConfirmed;

  Duration get trackAge => lastDetectedAt.difference(firstDetectedAt);

  String get displayClass =>
      modelClass.isEmpty ? 'unknown' : '${modelClass[0].toUpperCase()}${modelClass.substring(1)}';
}

/// Current visible counts vs session-local active/cumulative track statistics.
class BioSenseCounts {
  const BioSenseCounts({
    this.visiblePeople = 0,
    this.visibleAnimals = 0,
    this.animalCategoryCounts = const {},
    this.activeTrackCount = 0,
    this.sessionTracksCreated = 0,
    this.suppressedScreenDetections = 0,
  });

  final int visiblePeople;
  final int visibleAnimals;
  final Map<String, int> animalCategoryCounts;

  /// Confirmed active tracks (visible + short-term occluded).
  final int activeTrackCount;

  /// Session-level stat only — never represents unique real-world individuals.
  final int sessionTracksCreated;

  /// Detections suppressed because they fell inside a detected screen/device box.
  final int suppressedScreenDetections;

  int get totalVisibleEntities => visiblePeople + visibleAnimals;
}
