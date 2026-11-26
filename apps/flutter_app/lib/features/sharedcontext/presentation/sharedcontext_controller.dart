import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../data/conversation_message.dart';
import '../data/conversation_store.dart';
import '../data/speech_service.dart';

enum SharedContextStatus { idle, initializing, listening, error, unsupported }

/// Owns the SharedContext conversation without ever rewriting user text.
class SharedContextController extends ChangeNotifier {
  SharedContextController({
    SpeechRecognizer? recognizer,
    SpeechSynthesizer? synthesizer,
    ConversationStore? store,
    Future<bool> Function()? microphonePermission,
  })  : _recognizer = recognizer ?? PluginSpeechRecognizer(),
        _synthesizer = synthesizer ?? PluginSpeechSynthesizer(),
        _store = store ?? InMemoryConversationStore(),
        _permission = microphonePermission ?? _defaultPermission {
    _resultSubscription = _recognizer.results.listen(_onSpeechResult);
    _errorSubscription = _recognizer.errors.listen(_onSpeechError);
  }

  final SpeechRecognizer _recognizer;
  final SpeechSynthesizer _synthesizer;
  final ConversationStore _store;
  final Future<bool> Function() _permission;

  late final StreamSubscription<SpeechEvent> _resultSubscription;
  late final StreamSubscription<String> _errorSubscription;

  static Future<bool> _defaultPermission() async =>
      (await Permission.microphone.request()).isGranted;

  SharedContextStatus status = SharedContextStatus.idle;
  String? errorMessage;

  /// The current transcript/draft. The user may edit it at any time.
  String draft = '';
  List<ConversationMessage> messages = const [];

  /// Applied to all TTS output; set from accessibility settings by the UI.
  double speechRate = 1.0;

  bool get hasMessages => messages.isNotEmpty;
  bool get isListening => status == SharedContextStatus.listening;

  Future<void> initialize() async {
    status = SharedContextStatus.initializing;
    errorMessage = null;
    notifyListeners();
    try {
      messages = await _store.load();
      final available = await _recognizer.initialize();
      status = available ? SharedContextStatus.idle : SharedContextStatus.unsupported;
      if (!available) errorMessage = 'Speech recognition is not available on this device.';
      notifyListeners();
    } catch (error) {
      status = SharedContextStatus.error;
      errorMessage = 'Could not initialise speech recognition: $error';
      notifyListeners();
    }
  }

  Future<void> startListening() async {
    if (status == SharedContextStatus.listening) return;
    errorMessage = null;
    if (!await _permission()) {
      status = SharedContextStatus.error;
      errorMessage = 'Microphone permission was denied.';
      notifyListeners();
      return;
    }
    try {
      if (!_recognizer.isAvailable) await _recognizer.initialize();
      draft = '';
      await _recognizer.start();
      status = SharedContextStatus.listening;
      notifyListeners();
    } catch (error) {
      status = SharedContextStatus.error;
      errorMessage = 'Could not start listening: $error';
      notifyListeners();
    }
  }

  Future<void> stopListening() async {
    if (!isListening) return;
    try {
      await _recognizer.stop();
    } catch (_) {
      // Best effort; the UI returns to idle either way.
    }
    status = SharedContextStatus.idle;
    notifyListeners();
  }

  void _onSpeechResult(SpeechEvent event) {
    // Replace the draft with the recogniser's current transcript. Never alter
    // the text: the user confirms or edits it explicitly afterwards.
    draft = event.text;
    notifyListeners();
  }

  void _onSpeechError(String error) {
    if (!isListening) return;
    status = SharedContextStatus.error;
    errorMessage = 'Recognition failed: $error';
    notifyListeners();
  }

  void updateDraft(String text) {
    draft = text;
    notifyListeners();
  }

  void clearDraft() {
    draft = '';
    notifyListeners();
  }

  Future<void> confirmDraft({
    required String sender,
    required String channel,
  }) async {
    final text = draft;
    if (text.trim().isEmpty) return;
    final message = ConversationMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: text,
      sender: sender,
      channel: channel,
      createdAt: DateTime.now(),
    );
    final updated = List<ConversationMessage>.from(messages)..add(message);
    messages = List.unmodifiable(updated);
    await _store.save(messages);
    AppFeedback.selection();
    AppVoice.announce('Message added');
    draft = '';
    notifyListeners();
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await _synthesizer.speak(text, rate: speechRate);
    } catch (error) {
      errorMessage = 'Speech output failed: $error';
      notifyListeners();
    }
  }

  Future<void> clearConversation() async {
    messages = const [];
    draft = '';
    await _store.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _resultSubscription.cancel();
    _errorSubscription.cancel();
    unawaited(_recognizer.dispose());
    unawaited(_synthesizer.dispose());
    super.dispose();
  }
}
