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
    Future<ConversationStore> Function()? storeLoader,
    Future<bool> Function()? microphonePermission,
  })  : _recognizer = recognizer ?? PluginSpeechRecognizer(),
        _synthesizer = synthesizer ?? PluginSpeechSynthesizer(),
        _store = store,
        _storeLoader = storeLoader,
        _permission = microphonePermission ?? _defaultPermission {
    _resultSubscription = _recognizer.results.listen(_onSpeechResult);
    _errorSubscription = _recognizer.errors.listen(_onSpeechError);
    _statusSubscription = _recognizer.statuses.listen(_onSpeechStatus);
  }

  final SpeechRecognizer _recognizer;
  final SpeechSynthesizer _synthesizer;
  ConversationStore? _store;
  final Future<ConversationStore> Function()? _storeLoader;
  final Future<bool> Function() _permission;

  late final StreamSubscription<SpeechEvent> _resultSubscription;
  late final StreamSubscription<String> _errorSubscription;
  late final StreamSubscription<String> _statusSubscription;

  bool _disposed = false;
  bool _confirming = false;

  static Future<bool> _defaultPermission() async =>
      (await Permission.microphone.request()).isGranted;

  SharedContextStatus status = SharedContextStatus.idle;
  String? errorMessage;

  /// The current transcript/draft. The user may edit it at any time.
  String draft = '';
  List<ConversationMessage> messages = const [];

  /// Applied to all TTS output; set from accessibility settings by the UI.
  double speechRate = 1.0;
  bool isSpeaking = false;

  bool get hasMessages => messages.isNotEmpty;
  bool get isListening => status == SharedContextStatus.listening;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<ConversationStore> _resolveStore() async {
    if (_store != null) return _store!;
    if (_storeLoader != null) {
      return _store = await _storeLoader();
    }
    return _store = InMemoryConversationStore();
  }

  Future<void> initialize() async {
    status = SharedContextStatus.initializing;
    errorMessage = null;
    _notify();
    try {
      final store = await _resolveStore();
      final loaded = await store.load();
      if (_disposed) return;
      messages = loaded;
      _notify();
    } catch (error) {
      if (_disposed) return;
      status = SharedContextStatus.error;
      errorMessage = 'Could not load conversation: $error';
      _notify();
      return;
    }
    try {
      final available = await _recognizer.initialize();
      if (_disposed) return;
      status = available ? SharedContextStatus.idle : SharedContextStatus.unsupported;
      if (!available) errorMessage = 'Speech recognition is not available on this device.';
      _notify();
    } catch (error) {
      if (_disposed) return;
      status = SharedContextStatus.error;
      errorMessage = 'Could not initialise speech recognition: $error';
      _notify();
    }
  }

  Future<void> startListening() async {
    if (status == SharedContextStatus.listening) return;
    errorMessage = null;
    if (!await _permission()) {
      if (_disposed) return;
      status = SharedContextStatus.error;
      errorMessage = 'Microphone permission was denied.';
      _notify();
      return;
    }
    try {
      final ok = _recognizer.isAvailable ? true : await _recognizer.initialize();
      if (_disposed) return;
      if (!ok) {
        status = SharedContextStatus.unsupported;
        errorMessage = 'Speech recognition is not available on this device.';
        _notify();
        return;
      }
      await _recognizer.start();
      if (_disposed) return;
      status = SharedContextStatus.listening;
      _notify();
    } catch (error) {
      if (_disposed) return;
      status = SharedContextStatus.error;
      errorMessage = 'Could not start listening: $error';
      _notify();
    }
  }

  Future<void> stopListening() async {
    if (!isListening) return;
    try {
      await _recognizer.stop();
    } catch (_) {
      // Best effort; the UI returns to idle either way.
    }
    if (_disposed) return;
    status = SharedContextStatus.idle;
    _notify();
  }

  void _onSpeechResult(SpeechEvent event) {
    if (_disposed) return;
    // Replace the draft with the recogniser's current transcript. Never alter
    // the text: the user confirms or edits it explicitly afterwards.
    draft = event.text;
    _notify();
  }

  void _onSpeechError(String error) {
    if (_disposed || !isListening) return;
    status = SharedContextStatus.error;
    errorMessage = 'Recognition failed: $error';
    _notify();
  }

  void _onSpeechStatus(String recognizerStatus) {
    if (_disposed) return;
    if (recognizerStatus == 'notListening' || recognizerStatus == 'done') {
      if (status == SharedContextStatus.listening) {
        status = SharedContextStatus.idle;
        _notify();
      }
    }
  }

  void dismissError() {
    if (errorMessage == null && status != SharedContextStatus.error) return;
    errorMessage = null;
    if (status == SharedContextStatus.error) {
      status = SharedContextStatus.idle;
    }
    _notify();
  }

  void updateDraft(String text) {
    draft = text;
    _notify();
  }

  void clearDraft() {
    draft = '';
    _notify();
  }

  Future<void> confirmDraft({
    required String sender,
    required String channel,
    String? provenance,
  }) async {
    if (_confirming) return;
    final text = draft;
    if (text.trim().isEmpty) return;
    _confirming = true;
    try {
      if (isListening) {
        await stopListening();
      }
      if (_disposed) return;
      draft = '';
      final resolvedProvenance = provenance ??
          switch (channel) {
            'speech' => 'speech',
            'isl' => 'isl_confirmed',
            'asl' => 'asl_confirmed',
            _ => 'typed',
          };
      final message = ConversationMessage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        text: text,
        sender: sender,
        channel: channel,
        provenance: resolvedProvenance,
        createdAt: DateTime.now(),
      );
      final updated = List<ConversationMessage>.from(messages)..add(message);
      messages = List.unmodifiable(updated);
      _notify();

      final store = await _resolveStore();
      await store.save(messages);
      AppFeedback.selection();
      AppVoice.announce('Message added');
    } catch (error) {
      if (_disposed) return;
      errorMessage = 'Could not save message: $error';
      _notify();
    } finally {
      _confirming = false;
    }
  }

  Future<void> editMessage(String id, String newText) async {
    if (_disposed || newText.trim().isEmpty) return;
    final index = messages.indexWhere((message) => message.id == id);
    if (index == -1) return;
    final existing = messages[index];
    if (existing.text == newText) return;
    final updated = List<ConversationMessage>.from(messages);
    updated[index] = existing.copyWith(text: newText, edited: true);
    messages = List.unmodifiable(updated);
    _notify();
    try {
      final store = await _resolveStore();
      await store.save(messages);
      AppFeedback.selection();
    } catch (error) {
      if (!_disposed) {
        errorMessage = 'Could not update message: $error';
        _notify();
      }
    }
  }

  Future<void> deleteMessage(String id) async {
    if (_disposed) return;
    final exists = messages.any((message) => message.id == id);
    if (!exists) return;
    messages = List.unmodifiable(
      messages.where((message) => message.id != id),
    );
    _notify();
    try {
      final store = await _resolveStore();
      await store.save(messages);
      AppFeedback.selection();
    } catch (error) {
      if (!_disposed) {
        errorMessage = 'Could not delete message: $error';
        _notify();
      }
    }
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    errorMessage = null;
    isSpeaking = true;
    _notify();
    try {
      await _synthesizer.speak(text, rate: speechRate);
    } catch (error) {
      if (!_disposed) {
        errorMessage = 'Speech output failed: $error';
      }
    } finally {
      if (!_disposed) {
        isSpeaking = false;
        _notify();
      }
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _synthesizer.stop();
    } catch (error) {
      if (!_disposed) {
        errorMessage = 'Could not stop speech output: $error';
      }
    } finally {
      if (!_disposed) {
        isSpeaking = false;
        _notify();
      }
    }
  }

  Future<void> clearConversation() async {
    messages = const [];
    draft = '';
    _notify();
    try {
      final store = await _resolveStore();
      await store.clear();
    } catch (error) {
      if (!_disposed) {
        errorMessage = 'Could not clear conversation: $error';
        _notify();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _resultSubscription.cancel();
    _errorSubscription.cancel();
    _statusSubscription.cancel();
    unawaited(_recognizer.dispose());
    unawaited(_synthesizer.dispose());
    super.dispose();
  }
}
