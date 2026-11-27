import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/biosense/presentation/biosense_screen.dart';
import 'package:neurosense_x/features/dashboard/presentation/dashboard_screen.dart';
import 'package:neurosense_x/features/gesturemind/presentation/gesturemind_screen.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/research_lab/presentation/research_lab_screen.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_screen.dart';
import 'package:neurosense_x/features/settings/presentation/settings_screen.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_screen.dart';
import 'package:neurosense_x/features/visualmemory/presentation/visualmemory_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final screens = <String, Widget>{
    'NeuroSense X': const DashboardScreen(),
    'GestureMind': const GestureMindScreen(),
    'MindPicture': const MindPictureScreen(),
    'SharedContext': const SharedContextScreen(),
    'SafePath': const SafePathScreen(),
    'VisualMemory': const VisualMemoryScreen(),
    'BioSense': const BioSenseScreen(),
    'Research Lab': const ResearchLabScreen(),
    'Settings': const SettingsScreen(),
  };

  for (final entry in screens.entries) {
    testWidgets('${entry.key} screen renders cleanly under Midnight theme', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.notRequested),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(dark: true),
            home: Scaffold(body: entry.value),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.textContaining(entry.key), findsWidgets);
    });
  }
}
