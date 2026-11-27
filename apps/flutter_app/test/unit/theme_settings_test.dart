import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('first-launch default is Midnight Dark (darkMode == true)', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(container.dispose);

    // Pre-loaded prefs resolve synchronously on frame 0 without AsyncLoading.
    final initialState = container.read(settingsProvider);
    expect(initialState.hasValue, isTrue);
    expect(initialState.requireValue.darkMode, isTrue);

    final settings = await container.read(settingsProvider.future);
    expect(settings.darkMode, isTrue);
  });

  test('legacy dark_mode=false without theme_explicitly_set_v2 opens in Midnight Dark', () async {
    SharedPreferences.setMockInitialValues({
      'dark_mode': false,
    });
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(container.dispose);

    final initial = await container.read(settingsProvider.future);
    expect(initial.darkMode, isTrue);

    // Changing an unrelated setting keeps Midnight Dark default active.
    await container
        .read(settingsProvider.notifier)
        .apply(initial.copyWith(hapticsEnabled: false));
    expect(prefs.getBool(SettingsNotifier.themeExplicitKey), isNull);

    final reloadedContainer = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(reloadedContainer.dispose);
    final reloaded = await reloadedContainer.read(settingsProvider.future);
    expect(reloaded.darkMode, isTrue);
    expect(reloaded.hapticsEnabled, isFalse);
  });

  test('explicit user toggle to Light persists across container rebuild and toggles back to Dark', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final firstContainer = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    final initial = await firstContainer.read(settingsProvider.future);
    expect(initial.darkMode, isTrue);

    await firstContainer.read(settingsProvider.notifier).apply(
          initial.copyWith(darkMode: false),
          markThemeExplicit: true,
        );
    firstContainer.dispose();

    expect(prefs.getBool('dark_mode'), isFalse);
    expect(prefs.getBool(SettingsNotifier.themeExplicitKey), isTrue);

    // Simulate app restart with a fresh ProviderContainer reading persisted prefs.
    final secondContainer = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    final afterRestartLight = await secondContainer.read(settingsProvider.future);
    expect(afterRestartLight.darkMode, isFalse);

    await secondContainer.read(settingsProvider.notifier).apply(
          afterRestartLight.copyWith(darkMode: true),
          markThemeExplicit: true,
        );
    secondContainer.dispose();

    expect(prefs.getBool('dark_mode'), isTrue);
    expect(prefs.getBool(SettingsNotifier.themeExplicitKey), isTrue);

    final thirdContainer = ProviderContainer(
      overrides: [
        initialPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(thirdContainer.dispose);
    final afterRestartDark = await thirdContainer.read(settingsProvider.future);
    expect(afterRestartDark.darkMode, isTrue);
  });
}
