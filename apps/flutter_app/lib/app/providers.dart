import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-controlled accessibility preferences, stored locally only.
class AccessibilitySettings {
  const AccessibilitySettings({
    this.darkMode = true,
    this.highContrast = false,
    this.fontScale = 1.0,
    this.speechRate = 1.0,
  });

  final bool darkMode;
  final bool highContrast;
  final double fontScale;
  final double speechRate;

  AccessibilitySettings copyWith({
    bool? darkMode,
    bool? highContrast,
    double? fontScale,
    double? speechRate,
  }) {
    return AccessibilitySettings(
      darkMode: darkMode ?? this.darkMode,
      highContrast: highContrast ?? this.highContrast,
      fontScale: fontScale ?? this.fontScale,
      speechRate: speechRate ?? this.speechRate,
    );
  }
}

final sharedPreferencesProvider =
    FutureProvider<SharedPreferences>((ref) => SharedPreferences.getInstance());

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AccessibilitySettings>(SettingsNotifier.new);

class SettingsNotifier extends AsyncNotifier<AccessibilitySettings> {
  @override
  Future<AccessibilitySettings> build() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    return AccessibilitySettings(
      darkMode: prefs.getBool('dark_mode') ?? true,
      highContrast: prefs.getBool('high_contrast') ?? false,
      fontScale: prefs.getDouble('font_scale') ?? 1.0,
      speechRate: prefs.getDouble('speech_rate') ?? 1.0,
    );
  }

  Future<void> update(AccessibilitySettings next) async {
    state = AsyncValue.data(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setBool('dark_mode', next.darkMode);
    await prefs.setBool('high_contrast', next.highContrast);
    await prefs.setDouble('font_scale', next.fontScale);
    await prefs.setDouble('speech_rate', next.speechRate);
  }
}
