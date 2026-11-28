import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/voice_feedback.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/sensors/background_shake_service.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/accessible_controls.dart';
import '../../../../shared/widgets/app_card.dart';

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

  Future<void> _update(
    AccessibilitySettings next, {
    bool markThemeExplicit = false,
  }) =>
      ref.read(settingsProvider.notifier).apply(
            next,
            markThemeExplicit: markThemeExplicit,
          );

  void _showSnackBar(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _toggleBackgroundShake(BuildContext context, bool value) async {
    if (value) {
      try {
        final status = await Permission.notification.request();
        if (!status.isGranted) {
          if (context.mounted) {
            _showSnackBar(
              context,
              'Notification permission is required for background shake.',
            );
          }
          return;
        }
        final started = await BackgroundShakeService().start();
        if (!started) {
          if (context.mounted) {
            _showSnackBar(
              context,
              'Could not start background shake service on this device.',
            );
          }
          return;
        }
      } catch (error) {
        if (context.mounted) {
          _showSnackBar(
            context,
            'Could not start background shake service: $error',
          );
        }
        return;
      }
    } else {
      try {
        await BackgroundShakeService().stop();
      } catch (error) {
        if (context.mounted) {
          _showSnackBar(
            context,
            'Could not stop background shake service: $error',
          );
        }
      }
    }
    await _update(current.copyWith(backgroundShakeEnabled: value));
  }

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
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await Future.wait([
      prefs.remove('dark_mode'),
      prefs.remove(SettingsNotifier.themeExplicitKey),
      prefs.remove('high_contrast'),
      prefs.remove('font_scale'),
      prefs.remove('speech_rate'),
      prefs.remove('haptics_enabled'),
      prefs.remove('voice_feedback_enabled'),
      prefs.remove('background_shake_enabled'),
      prefs.remove(SettingsNotifier.shakeTargetKey),
      prefs.remove(SettingsNotifier.ttsLanguageKey),
      prefs.remove(SettingsNotifier.simpleCareModeKey),
      prefs.remove(SettingsNotifier.audioDuckingKey),
      prefs.remove(SettingsNotifier.volumeTriggerKey),
      prefs.remove(SettingsNotifier.sosMultiShakeKey),
    ]);
    ref.invalidate(settingsProvider);
  }

  Future<void> _clearSavedRecords(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete saved records?'),
        content: const Text(
          'This removes saved VisualMemory observations, SharedContext '
          'conversations, and ISL practice progress from this device.',
        ),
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
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await Future.wait([
      prefs.remove('visual_memory_observations_v1'),
      prefs.remove('shared_context_messages_v1'),
      prefs.remove('isl_practiced_sign_ids_v1'),
    ]);
    ref.invalidate(recentActivityProvider);
    ref.read(appEventLogProvider.notifier).clear();
    if (context.mounted) {
      _showSnackBar(context, 'Deleted saved local records.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final fontScale = current.fontScale.clamp(
      AppTokens.minTextScale,
      AppTokens.maxTextScale,
    );
    final speechRate = current.speechRate.clamp(0.5, 2.0);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(AppStrings.settings, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppTokens.spaceXL),
              AppCard(
                padding: AppTokens.spaceS,
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Dark theme'),
                      value: current.darkMode,
                      onChanged: (value) => _update(
                        current.copyWith(darkMode: value),
                        markThemeExplicit: true,
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('High contrast'),
                      value: current.highContrast,
                      onChanged: (value) => _update(current.copyWith(highContrast: value)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Text size: ${fontScale.toStringAsFixed(2)}×'),
                    Slider(
                      value: fontScale,
                      min: AppTokens.minTextScale,
                      max: AppTokens.maxTextScale,
                      divisions: 12,
                      onChanged: (value) => _update(current.copyWith(fontScale: value)),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    Text('Speech speed: ${speechRate.toStringAsFixed(2)}×'),
                    Slider(
                      value: speechRate,
                      min: 0.5,
                      max: 2.0,
                      divisions: 6,
                      onChanged: (value) => _update(current.copyWith(speechRate: value)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                padding: AppTokens.spaceXS,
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
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceL,
                        vertical: AppTokens.spaceM,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Voice output language',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: AppTokens.spaceS),
                          Wrap(
                            spacing: AppTokens.spaceS,
                            runSpacing: AppTokens.spaceS,
                            children: [
                              for (final entry
                                  in AppVoice.supportedTtsLanguages.entries)
                                ChoiceChip(
                                  label: Text(entry.value),
                                  selected: current.ttsLanguage == entry.key,
                                  onSelected: (selected) {
                                    if (selected) {
                                      AppVoice.setLanguage(entry.key);
                                      _update(
                                        current.copyWith(ttsLanguage: entry.key),
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    AccessibleToggle(
                      title: 'Screen-reader audio ducking',
                      subtitle:
                          'Pause background voice alerts while TalkBack or microphone is active.',
                      value: current.audioDuckingEnabled,
                      onChanged: (value) =>
                          _update(current.copyWith(audioDuckingEnabled: value)),
                    ),
                    AccessibleToggle(
                      title: 'Simple / Care Mode',
                      subtitle:
                          'Large 4-button layout for elderly & cognitive accessibility; hides Research Lab.',
                      value: current.simpleCareMode,
                      onChanged: (value) =>
                          _update(current.copyWith(simpleCareMode: value)),
                    ),
                    AccessibleToggle(
                      title: 'Volume-button hold triggers Voice Mic',
                      subtitle:
                          'Hold Volume Up or Volume Down to start voice commands hands-free.',
                      value: current.volumeTriggerEnabled,
                      onChanged: (value) =>
                          _update(current.copyWith(volumeTriggerEnabled: value)),
                    ),
                    AccessibleToggle(
                      title: 'Background shake to open',
                      subtitle:
                          'Shake the phone to open SafePath, Voice Command, or GestureMind, even from the lock screen.',
                      value: current.backgroundShakeEnabled,
                      onChanged: (value) => _toggleBackgroundShake(context, value),
                    ),
                    AccessibleToggle(
                      title: 'Triple-shake Caregiver SOS',
                      subtitle:
                          '3 rapid shakes open emergency dialer for your ICE contact.',
                      value: current.sosMultiShakeEnabled,
                      onChanged: (value) =>
                          _update(current.copyWith(sosMultiShakeEnabled: value)),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceL,
                        vertical: AppTokens.spaceM,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Shake target',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: AppTokens.spaceS),
                          Wrap(
                            spacing: AppTokens.spaceS,
                            runSpacing: AppTokens.spaceS,
                            children: [
                              for (final target in ShakeTarget.values)
                                ChoiceChip(
                                  label: Text(target.label),
                                  selected: current.shakeTarget == target,
                                  onSelected: (selected) {
                                    if (selected) {
                                      _update(current.copyWith(shakeTarget: target));
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Privacy', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: AppTokens.spaceS),
                    const Text('Camera and microphone are never activated without a clear '
                        'user action and permission request.'),
                    const SizedBox(height: AppTokens.spaceL),
                    Wrap(
                      spacing: AppTokens.spaceM,
                      runSpacing: AppTokens.spaceS,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _clearLocalData(context),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Delete local preferences'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _clearSavedRecords(context),
                          icon: const Icon(Icons.layers_clear_outlined),
                          label: const Text('Delete saved records'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('About & safety', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: AppTokens.spaceS),
                    Text(AppStrings.disclaimer, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: AppTokens.spaceS),
                    Text(
                      'GestureMind uses HaGRIDv2 for 11 generic single-hand gestures and '
                      'separates Indian Sign Language (offline A–Z, 0–9, and vocabulary '
                      'reference; live ISL recognition requires a dedicated ISL model). '
                      'MindPicture runs EfficientDet-Lite0 for 2D-only bounding boxes (no '
                      'distance or depth). BioSense uses ESC-50 animal sounds under CC BY-NC '
                      '3.0 (43.37% experimental baseline). All inference runs offline.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceXL),
            ],
          ),
        ),
      ),
    );
  }
}
