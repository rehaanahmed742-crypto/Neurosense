import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/routing/app_router.dart';
import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/core/theme/app_tokens.dart';
import 'package:neurosense_x/features/settings/presentation/settings_screen.dart';
import 'package:neurosense_x/shared/widgets/app_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Settings exposes all accessibility controls and safety information', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: const Scaffold(body: SettingsScreen()),
      ),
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

  testWidgets('Text size slider supports up to 2.0x across 12 divisions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: const Scaffold(body: SettingsScreen()),
      ),
    ));
    await tester.pumpAndSettle();

    final slider = tester.widget<Slider>(find.byType(Slider).first);
    expect(slider.min, AppTokens.minTextScale);
    expect(slider.max, AppTokens.maxTextScale);
    expect(slider.divisions, 12);

    slider.onChanged?.call(AppTokens.maxTextScale);
    await tester.pumpAndSettle();
    expect(find.text('Text size: 2.00×'), findsOneWidget);
  });

  testWidgets('Background shake toggle shows SnackBar and stays off when start fails', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const permissionsChannel = MethodChannel('flutter.baseflow.com/permissions/methods');
    const shakeChannel = MethodChannel('com.neurosense.neurosense_x/shake');

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(permissionsChannel, (call) async {
      if (call.method == 'requestPermissions') {
        return <int, int>{Permission.notification.value: 1};
      }
      return 1;
    });
    messenger.setMockMethodCallHandler(shakeChannel, (call) async {
      if (call.method == 'startService') {
        throw PlatformException(code: 'START_FAILED', message: 'Blocked by OS');
      }
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(permissionsChannel, null);
      messenger.setMockMethodCallHandler(shakeChannel, null);
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final toggle = find.text('Background shake to open');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not start background shake service'), findsOneWidget);
    expect(container.read(settingsProvider).requireValue.backgroundShakeEnabled, isFalse);
  });

  testWidgets('Delete local preferences clears theme_explicitly_set_v2 and resets to dark mode', (tester) async {
    SharedPreferences.setMockInitialValues({
      'dark_mode': false,
      SettingsNotifier.themeExplicitKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [initialPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).requireValue.darkMode, isFalse);

    final deleteButton = find.text('Delete local preferences');
    await tester.ensureVisible(deleteButton);
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(prefs.getBool(SettingsNotifier.themeExplicitKey), isNull);
    expect(prefs.getBool('dark_mode'), isNull);
    expect(container.read(settingsProvider).requireValue.darkMode, isTrue);
  });

  testWidgets('Delete saved records clears VisualMemory, SharedContext, and ISL learning progress',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'visual_memory_observations_v1': '[{"id":"1","objectName":"Keys","relativePosition":"desk","confidence":0.9,"createdAt":"2026-11-27T10:00:00Z"}]',
      'shared_context_messages_v1': '[{"id":"1","text":"Hello","sender":"non_speaking_user","channel":"text","createdAt":"2026-11-27T10:00:00Z"}]',
      'isl_practiced_sign_ids_v1': '["alpha_a"]',
    });
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [initialPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final deleteRecordsBtn = find.text('Delete saved records');
    await tester.ensureVisible(deleteRecordsBtn);
    await tester.tap(deleteRecordsBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(prefs.getString('visual_memory_observations_v1'), isNull);
    expect(prefs.getString('shared_context_messages_v1'), isNull);
    expect(prefs.getString('isl_practiced_sign_ids_v1'), isNull);
  });

  testWidgets('Settings TTS locale chip updates ttsLanguage and exposes Simple Care & SOS toggles',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [initialPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Voice output language'), findsOneWidget);
    expect(find.text('Simple / Care Mode'), findsOneWidget);
    expect(find.text('Volume-button hold triggers Voice Mic'), findsOneWidget);
    expect(find.text('Screen-reader audio ducking'), findsOneWidget);
    expect(find.text('Triple-shake Caregiver SOS'), findsOneWidget);

    final hindiChip = find.text('Hindi (हिन्दी)');
    await tester.ensureVisible(hindiChip);
    await tester.tap(hindiChip);
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).requireValue.ttsLanguage, 'hi-IN');
    expect(prefs.getString(SettingsNotifier.ttsLanguageKey), 'hi-IN');
  });

  testWidgets('Simple Care Mode renders 4 oversized buttons and hides Research Lab in AppShell',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      SettingsNotifier.simpleCareModeKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
        permissionReaderProvider
            .overrideWithValue((_) async => DevicePermissionState.unavailable),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp.router(
            theme: AppTheme.buildTheme(dark: true),
            routerConfig: ref.watch(routerProvider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Voice Mic'), findsOneWidget);
    expect(find.text('SafePath'), findsOneWidget);
    expect(find.text('Vision'), findsWidgets);
    expect(find.text('Speak / Caregiver SOS'), findsOneWidget);
    expect(find.text('Switch off Simple Care Mode'), findsOneWidget);
    expect(find.text('Bundled models'), findsNothing);
    expect(find.text('Research Lab'), findsNothing);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Research Lab'), findsNothing);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('SafePath'), findsWidgets);

    // Close More sheet and switch off Simple Care Mode.
    await tester.tapAt(const Offset(20, 40));
    await tester.pumpAndSettle();

    final switchOffBtn = find.text('Switch off Simple Care Mode');
    await tester.ensureVisible(switchOffBtn);
    await tester.tap(switchOffBtn);
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).requireValue.simpleCareMode, isFalse);
    expect(find.text('Bundled models'), findsOneWidget);
  });

  testWidgets('Simple Care Mode hides Research Lab from wide NavigationRail',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      SettingsNotifier.simpleCareModeKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [initialPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: AppShell(
            currentPath: AppRoutes.settings,
            selectedIndex: AppNavigation.selectedIndex(AppRoutes.settings),
            child: const Text('settings-body'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('Research Lab'), findsNothing);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
