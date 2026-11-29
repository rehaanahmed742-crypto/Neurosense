import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:neurosense_x/features/farm/data/farm_scan_repository.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('insert, load, filter, update, delete', () async {
    final repo = SqliteFarmScanRepository(dbPath: inMemoryDatabasePath);
    final now = DateTime(2026, 5, 1, 10, 0);
    final scan = FarmScan(
      createdAt: now,
      farmName: 'Shed A',
      counts: const FarmCounts(sheep: 3, hens: 10),
      notes: 'morning',
    );
    final inserted = await repo.insert(scan);
    expect(inserted.id, isNotNull);

    final all = await repo.all();
    expect(all.length, 1);
    expect(all.first.farmName, 'Shed A');
    expect(all.first.counts.sheep, 3);

    // filter by farm
    final filtered = await repo.query(const FarmHistoryFilter(farmName: 'shed a'));
    expect(filtered.length, 1);

    // filter by class
    final byClass = await repo.query(const FarmHistoryFilter(farmClass: FarmClass.sheep));
    expect(byClass.length, 1);

    // date filter excludes
    final future = await repo.query(
      FarmHistoryFilter(from: now.add(const Duration(days: 1))),
    );
    expect(future, isEmpty);

    // update
    await repo.update(inserted.copyWith(counts: const FarmCounts(sheep: 5)));
    final updated = await repo.all();
    expect(updated.first.counts.sheep, 5);

    // delete
    await repo.delete(inserted.id!);
    expect(await repo.all(), isEmpty);

    await repo.close();
  });

  test('latest returns most recent', () async {
    final repo = SqliteFarmScanRepository(dbPath: inMemoryDatabasePath);
    await repo.insert(FarmScan(createdAt: DateTime(2026, 1, 1), farmName: 'A', counts: FarmCounts.zero));
    await repo.insert(FarmScan(createdAt: DateTime(2026, 2, 1), farmName: 'B', counts: FarmCounts.zero));
    final latest = await repo.latest();
    expect(latest?.farmName, 'B');
    await repo.close();
  });
}
