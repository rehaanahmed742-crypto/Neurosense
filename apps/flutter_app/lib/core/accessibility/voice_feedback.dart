import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Optional spoken announcements for key results, driven by Settings, plus
/// explicit on-demand speech via [speakNow].
abstract final class AppVoice {
  static bool enabled = false;
  static String languageCode = 'en-IN';
  static bool duckNonEssential = false;
  static bool audioDuckingEnabled = true;

  static const Map<String, String> supportedTtsLanguages = {
    'en-IN': 'English (India)',
    'hi-IN': 'Hindi (हिन्दी)',
    'ta-IN': 'Tamil (தமிழ்)',
    'te-IN': 'Telugu (తెలుగు)',
    'bn-IN': 'Bengali (বাংলা)',
    'mr-IN': 'Marathi (मराठी)',
    'kn-IN': 'Kannada (ಕನ್ನಡ)',
    'en-US': 'English (US)',
  };

  static final FlutterTts _tts = FlutterTts();

  static const Duration defaultCooldown = Duration(milliseconds: 1500);

  @visibleForTesting
  static Future<void> Function(String text)? speakerOverride;

  @visibleForTesting
  static Future<void> Function()? stopOverride;

  @visibleForTesting
  static Future<void> Function(double rate)? rateOverride;

  @visibleForTesting
  static Future<void> Function(String code)? languageOverride;

  @visibleForTesting
  static bool? screenReaderOverride;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static String? _lastAnnounceKey;
  static DateTime? _lastAnnounceAt;

  /// Returns whether a platform screen reader (e.g. TalkBack/VoiceOver) is active.
  static bool isScreenReaderActive() {
    if (screenReaderOverride != null) return screenReaderOverride!;
    try {
      return SemanticsBinding.instance.accessibilityFeatures.accessibleNavigation;
    } catch (_) {
      return false;
    }
  }

  /// Configures the active TTS speech rate (best-effort).
  static Future<void> setRate(double rate) async {
    try {
      if (rateOverride != null) {
        await rateOverride!(rate);
      } else {
        await _tts.setSpeechRate(rate);
      }
    } catch (_) {
      // Voice rate configuration is best-effort.
    }
  }

  /// Configures the active TTS language locale (best-effort).
  static Future<void> setLanguage(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    languageCode = trimmed;
    try {
      if (languageOverride != null) {
        await languageOverride!(trimmed);
      } else {
        await _tts.setLanguage(trimmed);
      }
    } catch (_) {
      // Voice language configuration is best-effort.
    }
  }

  /// Announces [message] when [enabled] is true, suppressing identical
  /// [announceKey] (or [message]) announcements within [cooldown], and pausing
  /// non-essential speech when screen-reader audio ducking is active.
  ///
  /// Returns `true` when speech was triggered.
  static Future<bool> announce(
    String message, {
    String? announceKey,
    Duration cooldown = defaultCooldown,
  }) async {
    if (!enabled) return false;
    if (audioDuckingEnabled && (duckNonEssential || isScreenReaderActive())) {
      return false;
    }
    final key = announceKey ?? message;
    final now = clock();
    final lastAt = _lastAnnounceAt;
    if (_lastAnnounceKey == key &&
        lastAt != null &&
        now.difference(lastAt) < cooldown) {
      return false;
    }
    _lastAnnounceKey = key;
    _lastAnnounceAt = now;
    try {
      if (speakerOverride != null) {
        await speakerOverride!(message);
      } else {
        await _tts.speak(message);
      }
      return true;
    } catch (_) {
      // Voice feedback is optional; never block the result on TTS failure.
      return false;
    }
  }

  /// Speaks [message] immediately on explicit user request, interrupting any
  /// prior utterance cleanly regardless of automatic [enabled] setting.
  static Future<void> speakNow(String message, {double? rate}) async {
    await stop();
    if (rate != null) {
      await setRate(rate);
    }
    try {
      if (speakerOverride != null) {
        await speakerOverride!(message);
      } else {
        await _tts.speak(message);
      }
    } catch (_) {
      // Never throw on TTS plugin failures.
    }
  }

  /// Stops active speech and clears announcement deduplication state.
  static Future<void> stop() async {
    _lastAnnounceKey = null;
    _lastAnnounceAt = null;
    try {
      if (stopOverride != null) {
        await stopOverride!();
      } else {
        await _tts.stop();
      }
    } catch (_) {
      // Stopping TTS is best-effort.
    }
  }

  @visibleForTesting
  static void resetForTest() {
    enabled = false;
    languageCode = 'en-IN';
    duckNonEssential = false;
    audioDuckingEnabled = true;
    speakerOverride = null;
    stopOverride = null;
    rateOverride = null;
    languageOverride = null;
    screenReaderOverride = null;
    clock = DateTime.now;
    _lastAnnounceKey = null;
    _lastAnnounceAt = null;
  }
}
