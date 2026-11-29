import '../../biosense/domain/biosense_entity.dart';
import '../../biosense/domain/detection_filter.dart';
import '../../mindpicture/data/object_detection.dart';

/// Livestock and people classes counted by the offline Farm Manager.
enum FarmClass {
  sheep('Sheep', 'sheep', 'sheep', 'sheep'),
  cows('Cows', 'cows', 'cow', 'cows'),
  hens('Hens', 'hens', 'hen', 'hens'),
  people('People', 'people', 'person', 'people');

  const FarmClass(this.label, this.dbColumn, this.singular, this.plural);

  final String label;
  final String dbColumn;
  final String singular;
  final String plural;

  String countLabel(int count) => '$count ${count == 1 ? singular : plural}';
}

/// Maps the bundled COCO detector classes to the four farm classes.
///
/// The EfficientDet-Lite0 asset has no `hen` class. Hen counts therefore use
/// the COCO `bird` class as an explicit proxy and are always labelled as such.
abstract final class FarmVisualCatalog {
  static const String detectorModelVersion =
      BioSenseVisualCatalog.detectorModelVersion;

  static const String henProxyModelClass = 'bird';

  static const Map<String, FarmClass> modelClassToFarmClass = {
    'sheep': FarmClass.sheep,
    'cow': FarmClass.cows,
    'bird': FarmClass.hens,
    'person': FarmClass.people,
  };

  static FarmClass? farmClassFor(String rawLabel) =>
      modelClassToFarmClass[BioSenseVisualCatalog.normalizeClass(rawLabel)];

  static bool isHenProxy(String rawLabel) =>
      BioSenseVisualCatalog.normalizeClass(rawLabel) == henProxyModelClass;
}

/// Immutable per-scan counts.
class FarmCounts {
  const FarmCounts({
    this.sheep = 0,
    this.cows = 0,
    this.hens = 0,
    this.people = 0,
  });

  final int sheep;
  final int cows;
  final int hens;
  final int people;

  static const FarmCounts zero = FarmCounts();

  int get total => sheep + cows + hens + people;
  bool get isEmpty => total == 0;

  int of(FarmClass farmClass) => switch (farmClass) {
        FarmClass.sheep => sheep,
        FarmClass.cows => cows,
        FarmClass.hens => hens,
        FarmClass.people => people,
      };

  Map<FarmClass, int> asMap() => {
        for (final farmClass in FarmClass.values) farmClass: of(farmClass),
      };

  FarmCounts withCount(FarmClass farmClass, int value) {
    final safe = value < 0 ? 0 : value;
    return switch (farmClass) {
      FarmClass.sheep => FarmCounts(
          sheep: safe,
          cows: cows,
          hens: hens,
          people: people,
        ),
      FarmClass.cows => FarmCounts(
          sheep: sheep,
          cows: safe,
          hens: hens,
          people: people,
        ),
      FarmClass.hens => FarmCounts(
          sheep: sheep,
          cows: cows,
          hens: safe,
          people: people,
        ),
      FarmClass.people => FarmCounts(
          sheep: sheep,
          cows: cows,
          hens: hens,
          people: safe,
        ),
    };
  }

  FarmCounts adjusted(FarmClass farmClass, int delta) =>
      withCount(farmClass, (of(farmClass) + delta).clamp(0, 999));
}

/// Optional expected range for one class on one farm.
class FarmExpectedRange {
  const FarmExpectedRange({this.min, this.max});

  final int? min;
  final int? max;

  bool get isSet => min != null || max != null;
  bool get isValid => min == null || max == null || min! <= max!;

  bool isLow(int count) => min != null && count < min!;
  bool isHigh(int count) => max != null && count > max!;

  String describe() {
    if (min != null && max != null) return '$min–$max';
    if (min != null) return 'at least $min';
    if (max != null) return 'at most $max';
    return 'not set';
  }

  Map<String, Object?> toJson() => {'min': min, 'max': max};

  static FarmExpectedRange? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final min = (raw['min'] as num?)?.toInt();
    final max = (raw['max'] as num?)?.toInt();
    final range = FarmExpectedRange(min: min, max: max);
    return range.isValid ? range : null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FarmExpectedRange && min == other.min && max == other.max;

  @override
  int get hashCode => Object.hash(min, max);
}

enum FarmAlertDirection { low, high }

/// A real range breach computed from saved/current counts.
class FarmAlert {
  const FarmAlert({
    required this.farmClass,
    required this.actual,
    required this.expected,
    required this.direction,
  });

  final FarmClass farmClass;
  final int actual;
  final FarmExpectedRange expected;
  final FarmAlertDirection direction;

  String get headline =>
      '${farmClass.label} ${direction == FarmAlertDirection.low ? 'low' : 'high'} today';

  String get detail =>
      '$headline — ${farmClass.countLabel(actual)}, expected ${expected.describe()}.';
}

List<FarmAlert> evaluateFarmAlerts({
  required FarmCounts counts,
  required Map<FarmClass, FarmExpectedRange> ranges,
}) {
  final alerts = <FarmAlert>[];
  for (final farmClass in FarmClass.values) {
    final range = ranges[farmClass];
    if (range == null || !range.isSet) continue;
    final actual = counts.of(farmClass);
    if (range.isLow(actual)) {
      alerts.add(
        FarmAlert(
          farmClass: farmClass,
          actual: actual,
          expected: range,
          direction: FarmAlertDirection.low,
        ),
      );
    } else if (range.isHigh(actual)) {
      alerts.add(
        FarmAlert(
          farmClass: farmClass,
          actual: actual,
          expected: range,
          direction: FarmAlertDirection.high,
        ),
      );
    }
  }
  return alerts;
}

/// Coarse frame-quality evidence used to refuse fabricated counts.
class FarmFrameQuality {
  const FarmFrameQuality({
    required this.meanLuma,
    required this.edgeEnergy,
  });

  /// Mean luma normalised to 0..1.
  final double meanLuma;

  /// Mean absolute luma gradient normalised to 0..1.
  final double edgeEnergy;

  // ponytail: fixed luma/edge thresholds; recalibrate per device if farm
  // lighting varies widely. The upgrade path is a short calibration screen.
  static const double darkMeanThreshold = 0.16;
  static const double blurEdgeThreshold = 0.015;

  bool get isTooDark => meanLuma < darkMeanThreshold;
  bool get isTooBlurry => edgeEnergy < blurEdgeThreshold;
  bool get isUsable => !isTooDark && !isTooBlurry;

  String? get reason {
    if (isTooDark) {
      return 'The frame is too dark to count reliably.';
    }
    if (isTooBlurry) {
      return 'The frame looks blurry or featureless.';
    }
    return null;
  }
}

/// One counted detection with its 2D image position cue.
class FarmDetection {
  const FarmDetection({
    required this.farmClass,
    required this.modelClass,
    required this.confidence,
    required this.position,
    required this.box,
    required this.isProxy,
  });

  final FarmClass farmClass;
  final String modelClass;
  final double confidence;

  /// `left`, `center`, `right`, or `unknown` in upright image coordinates.
  final String position;
  final BioSenseBox box;
  final bool isProxy;

  String get displayLabel =>
      isProxy ? 'Hen (bird proxy)' : farmClass.singular;
}

/// Detection output plus confidence, position, quality, and uncertainty state.
class FarmCountResult {
  const FarmCountResult({
    required this.counts,
    required this.confidences,
    required this.detections,
    required this.timestamp,
    required this.modelVersion,
    this.quality,
    this.uncertainReason,
  });

  factory FarmCountResult.uncertain({
    required String reason,
    DateTime? timestamp,
    String modelVersion = FarmVisualCatalog.detectorModelVersion,
    FarmFrameQuality? quality,
  }) {
    return FarmCountResult(
      counts: FarmCounts.zero,
      confidences: const {},
      detections: const [],
      timestamp: timestamp ?? DateTime.now(),
      modelVersion: modelVersion,
      quality: quality,
      uncertainReason: reason,
    );
  }

  final FarmCounts counts;
  final Map<FarmClass, double> confidences;
  final List<FarmDetection> detections;
  final DateTime timestamp;
  final String modelVersion;
  final FarmFrameQuality? quality;
  final String? uncertainReason;

  bool get isUncertain => uncertainReason != null;

  bool get usesHenProxy => detections.any((detection) => detection.isProxy);

  double get overallConfidence {
    if (detections.isEmpty) return 0.0;
    final total = detections.fold<double>(
      0.0,
      (sum, detection) => sum + detection.confidence,
    );
    return total / detections.length;
  }

  double confidenceFor(FarmClass farmClass) =>
      confidences[farmClass] ?? 0.0;

  String positionsFor(FarmClass farmClass) {
    final positions = <String>[];
    for (final detection in detections) {
      if (detection.farmClass == farmClass &&
          detection.position != 'unknown' &&
          !positions.contains(detection.position)) {
        positions.add(detection.position);
      }
    }
    return positions.isEmpty ? 'no position cue' : positions.join(', ');
  }

  String summaryFor(FarmClass farmClass) {
    if (isUncertain) {
      return '${farmClass.label} count is uncertain. '
          '${uncertainReason ?? 'Verify manually.'}';
    }
    final confidence = (confidenceFor(farmClass) * 100).round();
    return '${farmClass.countLabel(counts.of(farmClass))} counted. '
        'Confidence $confidence percent. Verify manually.';
  }

  String get spokenSummary {
    if (isUncertain) {
      return 'Count uncertain. ${uncertainReason ?? 'Verify manually.'}';
    }
    final parts = <String>[
      for (final farmClass in FarmClass.values)
        if (counts.of(farmClass) > 0) farmClass.countLabel(counts.of(farmClass)),
    ];
    final counted =
        parts.isEmpty ? 'no sheep, cows, hens, or people' : parts.join(', ');
    return 'Counted $counted. Overall confidence '
        '${(overallConfidence * 100).round()} percent. Verify manually.';
  }

  List<BioSenseEntity> toOverlayEntities() {
    return [
      for (var i = 0; i < detections.length; i++)
        BioSenseEntity(
          trackId: '${detections[i].displayLabel} ${i + 1}',
          category: detections[i].farmClass == FarmClass.people
              ? BioSenseCategory.person
              : BioSenseCategory.animal,
          modelClass: detections[i].farmClass.singular.toLowerCase(),
          confidence: detections[i].confidence,
          boundingBox: detections[i].box,
          horizontalPosition: detections[i].position,
          firstDetectedAt: timestamp,
          lastDetectedAt: timestamp,
          visibilityStatus: BioSenseVisibilityStatus.visible,
          motionStatus: BioSenseMotionStatus.unknown,
          motionDirection: BioSenseMotionDirection.unknown,
          posture: BioSensePosture.unknown,
          evidenceSource: 'farm_camera',
          modelVersion: modelVersion,
        ),
    ];
  }
}

/// Counts living classes from a detector frame. Non-target COCO classes are
/// ignored. A dark, blurry, or unassessable frame is returned as uncertain.
FarmCountResult countFarmObjects({
  required List<DetectedObject> objects,
  required int imageWidth,
  required int imageHeight,
  FarmFrameQuality? quality,
  String modelVersion = FarmVisualCatalog.detectorModelVersion,
  DateTime? timestamp,
  BioSenseDetectionFilter filter = const BioSenseDetectionFilter(),
}) {
  final filtered = filter.filter(
    objects: objects,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );

  final detections = <FarmDetection>[];
  final countByClass = <FarmClass, int>{};
  final confidenceSum = <FarmClass, double>{};

  for (final detection in filtered.detections) {
    final farmClass = FarmVisualCatalog.farmClassFor(detection.modelClass);
    if (farmClass == null) continue;
    detections.add(
      FarmDetection(
        farmClass: farmClass,
        modelClass: detection.modelClass,
        confidence: detection.confidence,
        position: detection.horizontalPosition,
        box: detection.box,
        isProxy: FarmVisualCatalog.isHenProxy(detection.modelClass),
      ),
    );
    countByClass[farmClass] = (countByClass[farmClass] ?? 0) + 1;
    confidenceSum[farmClass] =
        (confidenceSum[farmClass] ?? 0.0) + detection.confidence;
  }

  final counts = FarmCounts(
    sheep: countByClass[FarmClass.sheep] ?? 0,
    cows: countByClass[FarmClass.cows] ?? 0,
    hens: countByClass[FarmClass.hens] ?? 0,
    people: countByClass[FarmClass.people] ?? 0,
  );
  final confidences = <FarmClass, double>{
    for (final farmClass in FarmClass.values)
      farmClass: (countByClass[farmClass] ?? 0) == 0
          ? 0.0
          : (confidenceSum[farmClass] ?? 0.0) /
              (countByClass[farmClass] ?? 1),
  };

  String? uncertainReason;
  if (quality == null) {
    uncertainReason =
        'Frame quality could not be assessed. Verify manually before saving.';
  } else if (!quality.isUsable) {
    uncertainReason = quality.reason;
  } else if (counts.isEmpty) {
    uncertainReason =
        'No sheep, cows, hens, or people were detected. The frame may be '
        'empty, or the model may have missed them.';
  }

  return FarmCountResult(
    counts: counts,
    confidences: confidences,
    detections: List.unmodifiable(detections),
    timestamp: timestamp ?? DateTime.now(),
    modelVersion: modelVersion,
    quality: quality,
    uncertainReason: uncertainReason,
  );
}

/// A locally persisted farm scan.
class FarmScan {
  const FarmScan({
    this.id,
    required this.createdAt,
    required this.farmName,
    required this.counts,
    this.notes,
    this.thumbnailPath,
    this.locationLabel,
    this.confidences = const {},
  });

  final int? id;
  final DateTime createdAt;
  final String farmName;
  final FarmCounts counts;
  final String? notes;
  final String? thumbnailPath;
  final String? locationLabel;
  final Map<FarmClass, double> confidences;

  FarmScan copyWith({
    int? id,
    DateTime? createdAt,
    String? farmName,
    FarmCounts? counts,
    String? notes,
    String? thumbnailPath,
    String? locationLabel,
    Map<FarmClass, double>? confidences,
  }) {
    return FarmScan(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      farmName: farmName ?? this.farmName,
      counts: counts ?? this.counts,
      notes: notes ?? this.notes,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      locationLabel: locationLabel ?? this.locationLabel,
      confidences: confidences ?? this.confidences,
    );
  }

  String get summaryText {
    final parts = <String>[
      for (final farmClass in FarmClass.values)
        if (counts.of(farmClass) > 0) farmClass.countLabel(counts.of(farmClass)),
    ];
    return parts.isEmpty ? 'No animals or people counted' : parts.join(', ');
  }
}

/// History filters. [to] is exclusive so a day range is `[from, to)`.
class FarmHistoryFilter {
  const FarmHistoryFilter({
    this.farmName,
    this.from,
    this.to,
    this.farmClass,
  });

  final String? farmName;
  final DateTime? from;
  final DateTime? to;
  final FarmClass? farmClass;

  bool get isActive =>
      (farmName != null && farmName!.trim().isNotEmpty) ||
      from != null ||
      to != null ||
      farmClass != null;

  FarmHistoryFilter copyWith({
    String? farmName,
    DateTime? from,
    DateTime? to,
    FarmClass? farmClass,
    bool clearFarmName = false,
    bool clearDates = false,
    bool clearFarmClass = false,
  }) {
    return FarmHistoryFilter(
      farmName: clearFarmName ? null : (farmName ?? this.farmName),
      from: clearDates ? null : (from ?? this.from),
      to: clearDates ? null : (to ?? this.to),
      farmClass: clearFarmClass ? null : (farmClass ?? this.farmClass),
    );
  }
}

/// Dashboard aggregates computed only from saved scans.
class FarmDashboardData {
  const FarmDashboardData({
    this.latest,
    this.last7Totals = const {},
    this.previous7Totals = const {},
    this.last30Totals = const {},
    this.scanCountLast7Days = 0,
    this.scanCountLast30Days = 0,
    this.peakScan,
    this.alerts = const [],
  });

  final FarmScan? latest;
  final Map<FarmClass, int> last7Totals;
  final Map<FarmClass, int> previous7Totals;
  final Map<FarmClass, int> last30Totals;
  final int scanCountLast7Days;
  final int scanCountLast30Days;
  final FarmScan? peakScan;
  final List<FarmAlert> alerts;

  bool get hasScans => latest != null;

  int get last7Total =>
      last7Totals.values.fold(0, (sum, value) => sum + value);

  bool hasPreviousBaseline(FarmClass farmClass) =>
      (previous7Totals[farmClass] ?? 0) > 0;

  double? trendPercentFor(FarmClass farmClass) {
    final previous = previous7Totals[farmClass] ?? 0;
    if (previous == 0) return null;
    final current = last7Totals[farmClass] ?? 0;
    return ((current - previous) / previous) * 100.0;
  }
}

enum FarmVoiceAction {
  countSheep(FarmClass.sheep, 0),
  countCows(FarmClass.cows, 0),
  countHens(FarmClass.hens, 0),
  countPeople(FarmClass.people, 0),
  addSheep(FarmClass.sheep, 1),
  addCow(FarmClass.cows, 1),
  addHen(FarmClass.hens, 1),
  addPerson(FarmClass.people, 1),
  removeSheep(FarmClass.sheep, -1),
  removeCow(FarmClass.cows, -1),
  removeHen(FarmClass.hens, -1),
  removePerson(FarmClass.people, -1),
  saveCount(null, 0),
  showLastCount(null, 0),
  showAlerts(null, 0),
  exportCsv(null, 0),
  newFarm(null, 0);

  const FarmVoiceAction(this.farmClass, this.delta);

  final FarmClass? farmClass;
  final int delta;

  bool get isAdjustment => delta != 0 && farmClass != null;
}

/// A registered farm/shed in the local farm registry.
class FarmProfile {
  const FarmProfile({
    this.id,
    required this.name,
    this.locationLabel,
    this.notes,
    required this.createdAt,
    this.animalTypes = const [],
  });

  final int? id;
  final String name;
  final String? locationLabel;
  final String? notes;
  final DateTime createdAt;
  final List<String> animalTypes;

  FarmProfile copyWith({
    int? id,
    String? name,
    String? locationLabel,
    String? notes,
    DateTime? createdAt,
    List<String>? animalTypes,
  }) {
    return FarmProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      locationLabel: locationLabel ?? this.locationLabel,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      animalTypes: animalTypes ?? this.animalTypes,
    );
  }
}

enum FarmEventType {
  feeding('Feeding'),
  healthCheck('Health check'),
  medication('Medication'),
  birth('Birth'),
  mortality('Mortality'),
  other('Other');

  const FarmEventType(this.label);
  final String label;

  static FarmEventType fromName(String name) {
    return FarmEventType.values.firstWhere(
      (e) => e.name == name,
      orElse: () => FarmEventType.other,
    );
  }
}

/// A manual management event for a farm (feeding, health, etc.).
class FarmEvent {
  const FarmEvent({
    this.id,
    required this.farmName,
    required this.type,
    required this.date,
    this.count,
    this.notes,
  });

  final int? id;
  final String farmName;
  final FarmEventType type;
  final DateTime date;
  final int? count;
  final String? notes;

  FarmEvent copyWith({
    int? id,
    String? farmName,
    FarmEventType? type,
    DateTime? date,
    int? count,
    String? notes,
  }) {
    return FarmEvent(
      id: id ?? this.id,
      farmName: farmName ?? this.farmName,
      type: type ?? this.type,
      date: date ?? this.date,
      count: count ?? this.count,
      notes: notes ?? this.notes,
    );
  }
}
