import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/farm/data/farm_providers.dart';
import 'package:neurosense_x/features/farm/data/farm_scan_repository.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';
import 'package:neurosense_x/features/farm/presentation/farm_history_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders seeded scans and deletes', (tester) async {
    final repo = InMemoryFarmScanRepository(seed: [
      FarmScan(
        id: 1,
        createdAt: DateTime(2026, 1, 1, 9, 0),
        farmName: 'Shed A',
        counts: const FarmCounts(sheep: 2, hens: 5),
      ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          farmRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmHistoryScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.text('Shed A'), findsOneWidget);
    expect(find.textContaining('2 sheep'), findsOneWidget);

    // Delete flow
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Shed A'), findsNothing);
  });

  testWidgets('filter by class hides non-matching', (tester) async {
    final repo = InMemoryFarmScanRepository(seed: [
      FarmScan(id: 1, createdAt: DateTime(2026, 1, 1), farmName: 'A', counts: const FarmCounts(sheep: 2)),
      FarmScan(id: 2, createdAt: DateTime(2026, 1, 2), farmName: 'B', counts: const FarmCounts(cows: 1)),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [farmRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmHistoryScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Cows'));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(find.text('B'), findsOneWidget);
  });
}
