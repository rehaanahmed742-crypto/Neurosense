import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../app/providers.dart';
import '../core/accessibility/feedback.dart';
import '../core/accessibility/voice_feedback.dart';
import '../core/routing/app_router.dart';
import '../core/sensors/background_shake_service.dart';
import '../core/sensors/shake_detector.dart';
import '../core/theme/app_theme.dart';

class NeuroSenseApp extends ConsumerStatefulWidget {
  const NeuroSenseApp({super.key});

  @override
  ConsumerState<NeuroSenseApp> createState() => _NeuroSenseAppState();
}

class _NeuroSenseAppState extends ConsumerState<NeuroSenseApp> {
  late final ShakeDetector _shakeDetector;
  final BackgroundShakeService _backgroundShake = BackgroundShakeService();
  final List<DateTime> _recentShakeTimestamps = [];

  @override
  void initState() {
    super.initState();
    _shakeDetector = ShakeDetector.userAccelerometer(userAccelerometerEventStream());
    _shakeDetector.start(_onShake);
    _backgroundShake.onShake(_onBackgroundShake);
    ref.read(caregiverSosServiceProvider).listenForVolumeHold(_onVolumeHold);
    unawaited(_reconcileBackgroundShake());
  }

  void _onVolumeHold() {
    if (!mounted) return;
    final current =
        ref.read(settingsProvider).valueOrNull ?? const AccessibilitySettings();
    if (!current.volumeTriggerEnabled) return;
    AppFeedback.medium();
    unawaited(ref.read(voiceCommandProvider).listenOnce());
  }

  Future<void> _reconcileBackgroundShake() async {
    try {
      final settings = await ref.read(settingsProvider.future);
      if (!mounted) return;
      if (settings.backgroundShakeEnabled) {
        await _backgroundShake.start();
      } else {
        await _backgroundShake.stop();
      }
    } catch (_) {
      // Platform channel unavailable (e.g. desktop, web, or widget tests).
    }
  }

  @override
  void dispose() {
    _shakeDetector.stop();
    super.dispose();
  }

  void _onBackgroundShake() {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null || !settings.backgroundShakeEnabled) return;
    _onShake();
  }

  void _onShake() {
    if (!mounted) return;
    final router = ref.read(routerProvider);
    final settings =
        ref.read(settingsProvider).valueOrNull ?? const AccessibilitySettings();

    if (settings.sosMultiShakeEnabled) {
      final now = DateTime.now();
      _recentShakeTimestamps.removeWhere(
        (t) => now.difference(t) > const Duration(seconds: 4),
      );
      _recentShakeTimestamps.add(now);
      if (_recentShakeTimestamps.length >= 3) {
        _recentShakeTimestamps.clear();
        AppFeedback.heavy();
        unawaited(triggerCaregiverSos(ref, rate: settings.speechRate));
        return;
      }
    }

    AppFeedback.medium();

    switch (settings.shakeTarget) {
      case ShakeTarget.safePathAndVoice:
        if (router.state.uri.path != AppRoutes.safePath) {
          router.go(AppRoutes.safePath);
        }
        unawaited(ref.read(voiceCommandProvider).listenOnce());
      case ShakeTarget.safePath:
        if (router.state.uri.path != AppRoutes.safePath) {
          router.go(AppRoutes.safePath);
        }
        unawaited(AppVoice.speakNow('SafePath activated'));
      case ShakeTarget.voiceCommand:
        unawaited(ref.read(voiceCommandProvider).listenOnce());
      case ShakeTarget.vision:
        if (router.state.uri.path != AppRoutes.mindPicture) {
          router.go(AppRoutes.mindPicture);
        }
        unawaited(AppVoice.speakNow('Vision opened'));
      case ShakeTarget.gestureMind:
        if (router.state.uri.path != AppRoutes.gestureMind) {
          router.go(AppRoutes.gestureMind);
        }
        unawaited(AppVoice.speakNow('GestureMind opened'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final settings = ref.watch(settingsProvider);
    final voiceListening = ref.watch(
      voiceCommandProvider.select((controller) => controller.isListening),
    );
    final current = settings.valueOrNull ?? const AccessibilitySettings();
    AppFeedback.enabled = current.hapticsEnabled;
    AppVoice.enabled = current.voiceFeedbackEnabled;
    AppVoice.audioDuckingEnabled = current.audioDuckingEnabled;
    AppVoice.duckNonEssential = voiceListening;
    AppVoice.setRate(current.speechRate);
    AppVoice.setLanguage(current.ttsLanguage);

    return MaterialApp.router(
      title: 'NeuroSense X',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildTheme(
        dark: false,
        scale: 1.0,
        highContrast: current.highContrast,
      ),
      darkTheme: AppTheme.buildTheme(
        dark: true,
        scale: 1.0,
        highContrast: current.highContrast,
      ),
      themeMode: current.darkMode ? ThemeMode.dark : ThemeMode.light,
      routerConfig: router,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(current.fontScale),
            highContrast: current.highContrast || media.highContrast,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
