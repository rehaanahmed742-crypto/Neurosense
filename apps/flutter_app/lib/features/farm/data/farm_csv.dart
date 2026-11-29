import '../domain/farm_models.dart';

String buildFarmScansCsv(List<FarmScan> scans) {
  final buffer = StringBuffer();
  buffer.writeln(
    'id,created_at,farm_name,sheep,cows,hens,people,notes,location_label,'
    'conf_sheep,conf_cows,conf_hens,conf_people,thumbnail_path',
  );
  for (final scan in scans) {
    buffer.writeln(<Object?>[
      _csv(scan.id?.toString() ?? ''),
      _csv(scan.createdAt.toIso8601String()),
      _csv(scan.farmName),
      scan.counts.sheep,
      scan.counts.cows,
      scan.counts.hens,
      scan.counts.people,
      _csv(scan.notes ?? ''),
      _csv(scan.locationLabel ?? ''),
      (scan.confidences[FarmClass.sheep] ?? 0.0).toStringAsFixed(3),
      (scan.confidences[FarmClass.cows] ?? 0.0).toStringAsFixed(3),
      (scan.confidences[FarmClass.hens] ?? 0.0).toStringAsFixed(3),
      (scan.confidences[FarmClass.people] ?? 0.0).toStringAsFixed(3),
      _csv(scan.thumbnailPath ?? ''),
    ].join(','));
  }
  return buffer.toString();
}

String _csv(String value) {
  if (value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}
