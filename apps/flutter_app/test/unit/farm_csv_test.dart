import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/farm/data/farm_csv.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';

void main() {
  test('CSV builder escapes commas and quotes', () {
    final scan = FarmScan(
      id: 1,
      createdAt: DateTime(2026, 1, 2, 3, 4, 5),
      farmName: 'Farm, "A"',
      counts: const FarmCounts(sheep: 2, cows: 1),
      notes: 'line1\nline2',
    );
    final csv = buildFarmScansCsv([scan]);
    expect(csv, contains('"Farm, ""A"""'));
    expect(csv, contains('"line1\nline2"'));
    expect(csv.split('\n').first, contains('farm_name'));
  });

  test('empty list produces header only', () {
    final csv = buildFarmScansCsv(const []);
    expect(csv.trim().split('\n').length, 1);
  });
}
