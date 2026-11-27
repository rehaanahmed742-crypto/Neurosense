import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/sensors/background_shake_service.dart';
import '../../../../shared/widgets/accessible_controls.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return settings.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(child: Text('Could not load settings: $error')),
      data: (current) => _SettingsView(current: current, ref: ref),
    );
  }
}

class _SettingsView extends StatelessWidget {
  const _SettingsView({required this.current, required this.ref});

  final AccessibilitySettings current;
  final WidgetRef ref;

  Future<void> _update(AccessibilitySettings next) =>
      ref.read(settingsProvider.notifier).apply(next);

  Future<void> _clearLocalData(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete local data?'),
        content: const Text('This removes saved accessibility preferences from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.remove('dark_mode'),
      prefs.remove('high_contrast'),
      prefs.remove('font_scale'),
      prefs.remove('speech_rate'),
      prefs.remove('haptics_enabled'),
      prefs.remove('voice_feedback_enabled'),
      prefs.remove('background_shake_enabled'),
    ]);
    ref.invalidate(settingsProvider);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(AppStrings.settings, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Dark theme'),
                        value: current.darkMode,
                        onChanged: (value) => _update(current.copyWith(darkMode: value)),
                      ),
                      SwitchListTile(
                        title: const Text('High contrast'),
                        value: current.highContrast,
                        onChanged: (value) => _update(current.copyWith(highContrast: value)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Text size: ${current.fontScale.toStringAsFixed(2)}×'),
                      Slider(
                        value: current.fontScale,
                        min: 0.8,
                        max: 1.6,
                        divisions: 8,
                        onChanged: (value) => _update(current.copyWith(fontScale: value)),
                      ),
                      const SizedBox(height: 12),
                      Text('Speech speed: ${current.speechRate.toStringAsFixed(2)}×'),
                      Slider(
                        value: current.speechRate,
                        min: 0.5,
                        max: 2.0,
                        divisions: 6,
                        onChanged: (value) => _update(current.copyWith(speechRate: value)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    AccessibleToggle(
                      title: 'Haptic feedback',
                      subtitle: 'A short vibration on important actions.',
                      value: current.hapticsEnabled,
                      onChanged: (value) => _update(current.copyWith(hapticsEnabled: value)),
                    ),
                    AccessibleToggle(
                      title: 'Spoken feedback',
                      subtitle: 'Announce key results aloud when supported.',
                      value: current.voiceFeedbackEnabled,
                      onChanged: (value) => _update(current.copyWith(voiceFeedbackEnabled: value)),
                    ),
                    AccessibleToggle(
                      title: 'Background shake to open',
                      subtitle: 'Shake the phone to open GestureMind, even from the lock screen.',
                      value: current.backgroundShakeEnabled,
                      onChanged: (value) async {
                        if (value) {
                          final status = await Permission.notification.request();
                          if (!status.isGranted) return;
                          await BackgroundShakeService().start();
                        } else {
                          await BackgroundShakeService().stop();
                        }
                        await _update(current.copyWith(backgroundShakeEnabled: value));
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Privacy', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      const Text('Camera and microphone are never activated without a clear '
                          'user action and permission request.'),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: () => _clearLocalData(context),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete local preferences'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('About & safety', style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(AppStrings.disclaimer, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 8),
                      Text(
                        'GestureMind uses a HaGRIDv2 model for 11 generic single-hand '
                        'gestures — not ISL. BioSense uses ESC-50 animal sounds under '
                        'CC BY-NC 3.0. Both run offline from bundled manifests.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}
