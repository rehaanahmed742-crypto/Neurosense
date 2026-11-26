import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/features/settings/presentation/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Settings exposes all accessibility controls and safety information', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: SettingsScreen())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Dark theme'), findsOneWidget);
    expect(find.text('High contrast'), findsOneWidget);
    expect(find.text('Haptic feedback'), findsOneWidget);
    expect(find.text('Spoken feedback'), findsOneWidget);
    expect(find.textContaining('Text size'), findsWidgets);
    expect(find.textContaining('Speech speed'), findsWidgets);
    expect(find.text('About & safety'), findsOneWidget);
    expect(find.text('Delete local preferences'), findsOneWidget);
  });
}
