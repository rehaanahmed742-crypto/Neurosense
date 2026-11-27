import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/inference/manifest_model.dart';

/// User-controlled accessibility preferences, stored locally only.
class AccessibilitySettings {
  const AccessibilitySettings({
    this.darkMode = true,
    this.highContrast = false,
    this.fontScale = 1.0,
    this.speechRate = 1.0,
    this.hapticsEnabled = true,
    this.voiceFeedbackEnabled = false,
    this.backgroundShakeEnabled = false,
  });

  final bool darkMode;
  final bool highContrast;
  final double fontScale;
  final double speechRate;
  final bool hapticsEnabled;
  final bool voiceFeedbackEnabled;
  final bool backgroundShakeEnabled;

  AccessibilitySettings copyWith({
    bool? darkMode,
    bool? highContrast,
    double? fontScale,
    double? speechRate,
    bool? hapticsEnabled,
    bool? voiceFeedbackEnabled,
    bool? backgroundShakeEnabled,
  }) {
    return AccessibilitySettings(
      darkMode: darkMode ?? this.darkMode,
      highContrast: highContrast ?? this.highContrast,
      fontScale: fontScale ?? this.fontScale,
      speechRate: speechRate ?? this.speechRate,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      voiceFeedbackEnabled: voiceFeedbackEnabled ?? this.voiceFeedbackEnabled,
      backgroundShakeEnabled: backgroundShakeEnabled ?? this.backgroundShakeEnabled,
    );
  }
}

/// Real model metadata read from the bundled manifests — never hardcoded.
class ModelInfo {
  const ModelInfo({
    required this.name,
    required this.version,
    required this.inputSize,
    required this.labels,
    required this.accuracy,
    required this.macroF1,
    required this.datasetSource,
  });

  final String name;
  final String version;
  final int inputSize;
  final int labels;
  final double? accuracy;
  final double? macroF1;
  final String datasetSource;
}

final modelStatusProvider = FutureProvider<List<ModelInfo>>((ref) async {
  const paths = [
    'assets/models/hagridv2-singlehand-mlp-v1.json',
    'assets/models/biosense-esc50-mlp-v1.json',
  ];
  final models = <ModelInfo>[];
  for (final path in paths) {
    try {
      final manifest = parseManifestString(await rootBundle.loadString(path));
      final metadata = manifest.metrics;
      models.add(
        ModelInfo(
          name: manifest.name,
          version: manifest.modelVersion,
          inputSize: manifest.inputSize,
          labels: manifest.labels.length,
          accuracy: (metadata['accuracy'] as num?)?.toDouble(),
          macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
          datasetSource: (metadata['source'] ?? 'Bundled model') as String,
        ),
      );
    } catch (_) {
      // A missing manifest is surfaced as an empty status, never fabricated.
    }
  }
  return models;
});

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
      hapticsEnabled: prefs.getBool('haptics_enabled') ?? true,
      voiceFeedbackEnabled: prefs.getBool('voice_feedback_enabled') ?? false,
      backgroundShakeEnabled: prefs.getBool('background_shake_enabled') ?? false,
    );
  }

  Future<void> apply(AccessibilitySettings next) async {
    state = AsyncValue.data(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setBool('dark_mode', next.darkMode);
    await prefs.setBool('high_contrast', next.highContrast);
    await prefs.setDouble('font_scale', next.fontScale);
    await prefs.setDouble('speech_rate', next.speechRate);
    await prefs.setBool('haptics_enabled', next.hapticsEnabled);
    await prefs.setBool('voice_feedback_enabled', next.voiceFeedbackEnabled);
    await prefs.setBool('background_shake_enabled', next.backgroundShakeEnabled);
  }
}
