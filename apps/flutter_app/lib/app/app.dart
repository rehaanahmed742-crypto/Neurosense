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

  @override
  void initState() {
    super.initState();
    _shakeDetector = ShakeDetector.userAccelerometer(userAccelerometerEventStream());
    _shakeDetector.start(_onShake);
    _backgroundShake.onShake(_onShake);
  }

  @override
  void dispose() {
    _shakeDetector.stop();
    super.dispose();
  }

  void _onShake() {
    final router = ref.read(routerProvider);
    if (router.state.uri.path == AppRoutes.gestureMind) return;
    router.go(AppRoutes.gestureMind);
    AppFeedback.medium();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final settings = ref.watch(settingsProvider);
    final current = settings.value ?? const AccessibilitySettings();
    AppFeedback.enabled = current.hapticsEnabled;
    AppVoice.enabled = current.voiceFeedbackEnabled;
    AppVoice.setRate(current.speechRate);

    return MaterialApp.router(
      title: 'NeuroSense X',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildTheme(
        dark: current.darkMode,
        scale: 1.0,
        highContrast: current.highContrast,
      ),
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
          data: media.copyWith(textScaler: TextScaler.linear(current.fontScale)),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
