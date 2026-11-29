import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/farm/data/farm_providers.dart';
import 'package:neurosense_x/features/farm/data/farm_scan_repository.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';
import 'package:neurosense_x/features/farm/presentation/farm_dashboard_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders last scan and totals', (tester) async {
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
        overrides: [farmRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmDashboardScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('Shed A'), findsWidgets);
    expect(find.text('Last 7 days'), findsOneWidget);
  });

  testWidgets('shows alert when range breached', (tester) async {
    final repo = InMemoryFarmScanRepository(seed: [
      FarmScan(
        id: 1,
        createdAt: DateTime.now(),
        farmName: 'Shed A',
        counts: const FarmCounts(hens: 2),
      ),
    ]);
    final controller = FarmRangeController();
    controller.attach(await _prefs());
    controller.setRange('Shed A', FarmClass.hens, const FarmExpectedRange(min: 5, max: 10));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          farmRepositoryProvider.overrideWithValue(repo),
          farmRangeControllerProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmDashboardScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('Hens low today', skipOffstage: false), findsWidgets);
  });
}

Future<dynamic> _prefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}
