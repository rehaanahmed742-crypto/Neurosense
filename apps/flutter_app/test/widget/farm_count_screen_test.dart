import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/farm/data/farm_detector.dart';
import 'package:neurosense_x/features/farm/data/farm_providers.dart';
import 'package:neurosense_x/features/farm/data/farm_scan_repository.dart';
import 'package:neurosense_x/features/farm/presentation/farm_count_screen.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';

class _FakeDetector implements FarmDetector {
  @override
  Future<DetectionResult> detectFile(String imagePath) async {
    return DetectionResult(
      objects: [
        DetectedObject(label: 'sheep', score: 0.9, left: 10, top: 10, right: 100, bottom: 100),
      ],
      imageWidth: 200,
      imageHeight: 200,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('farm count screen renders and shows verify manually', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          farmRepositoryProvider.overrideWithValue(InMemoryFarmScanRepository()),
          farmDetectorProvider.overrideWithValue(_FakeDetector()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmCountScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Verify manually'), findsWidgets);
    expect(find.text('Counts', skipOffstage: false), findsOneWidget);
  });

  testWidgets('manual increment updates count', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          farmRepositoryProvider.overrideWithValue(InMemoryFarmScanRepository()),
          farmDetectorProvider.overrideWithValue(_FakeDetector()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: FarmCountScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Find the sheep row's add button and tap.
    final addButtons = find.byIcon(Icons.add_circle_outline, skipOffstage: false);
    expect(addButtons, findsWidgets);
    await tester.ensureVisible(addButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(addButtons.first);
    await tester.pump();
    expect(find.text('1'), findsWidgets);
  });
}
