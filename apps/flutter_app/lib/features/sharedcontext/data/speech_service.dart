import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

class SpeechEvent {
  const SpeechEvent({required this.text, required this.finalResult});

  final String text;
  final bool finalResult;
}

/// Boundary around the platform speech recogniser, replaceable in tests.
abstract class SpeechRecognizer {
  Future<bool> initialize();
  bool get isAvailable;
  Future<bool> hasPermission();
  Stream<SpeechEvent> get results;
  Stream<String> get errors;
  Stream<String> get statuses;
  Future<void> start();
  Future<void> stop();
  Future<void> dispose();
}

class PluginSpeechRecognizer implements SpeechRecognizer {
  PluginSpeechRecognizer() {
    _speech = SpeechToText();
  }

  late final SpeechToText _speech;
  final _results = StreamController<SpeechEvent>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();

  @override
  Future<bool> initialize() => _speech.initialize(
        onError: (error) {
          if (!_errors.isClosed) _errors.add(error.errorMsg);
        },
        onStatus: (status) {
          if (!_statuses.isClosed) _statuses.add(status);
        },
      );

  @override
  bool get isAvailable => _speech.isAvailable;

  @override
  Future<bool> hasPermission() => _speech.hasPermission;

  @override
  Stream<SpeechEvent> get results => _results.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Stream<String> get statuses => _statuses.stream;

  @override
  Future<void> start() => _speech.listen(
        onResult: (result) {
          if (!_results.isClosed) {
            _results.add(
              SpeechEvent(text: result.recognizedWords, finalResult: result.finalResult),
            );
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: 'en_US',
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: false,
        ),
      );

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> dispose() async {
    if (!_results.isClosed) await _results.close();
    if (!_errors.isClosed) await _errors.close();
    if (!_statuses.isClosed) await _statuses.close();
    try {
      await _speech.cancel();
    } catch (_) {
      // Ignore plugin teardown errors on unsupported platforms or tests.
    }
  }
}

abstract class SpeechSynthesizer {
  Future<void> speak(String text, {required double rate});
  Future<void> stop();
  Future<void> dispose();
}

class PluginSpeechSynthesizer implements SpeechSynthesizer {
  PluginSpeechSynthesizer([FlutterTts? tts]) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;

  @override
  Future<void> speak(String text, {required double rate}) async {
    await _tts.setSpeechRate(rate);
    await _tts.speak(text);
  }

  @override
  Future<void> stop() => _tts.stop();

  @override
  Future<void> dispose() async {
    try {
      await _tts.stop();
    } catch (_) {
      // Ignore plugin teardown errors on unsupported platforms or tests.
    }
  }
}
