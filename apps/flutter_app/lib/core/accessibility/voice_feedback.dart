import 'package:flutter_tts/flutter_tts.dart';

/// Optional spoken announcements for key results, driven by Settings.
abstract final class AppVoice {
  static bool enabled = false;
  static final FlutterTts _tts = FlutterTts();

  static Future<void> setRate(double rate) => _tts.setSpeechRate(rate);

  static Future<void> announce(String message) async {
    if (!enabled) return;
    try {
      await _tts.speak(message);
    } catch (_) {
      // Voice feedback is optional; never block the result on TTS failure.
    }
  }
}
