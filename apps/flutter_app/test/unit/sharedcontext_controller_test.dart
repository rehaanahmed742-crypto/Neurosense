import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_message.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_controller.dart';

class FakeRecognizer implements SpeechRecognizer {
  final _results = StreamController<SpeechEvent>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();

  bool available = true;
  bool permission = true;
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<bool> initialize() async => available;

  @override
  bool get isAvailable => available;

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Stream<SpeechEvent> get results => _results.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Stream<String> get statuses => _statuses.stream;

  @override
  Future<void> start() async => startCount++;

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }

  void emit(String text) => _results.add(SpeechEvent(text: text, finalResult: true));
  void emitStatus(String status) => _statuses.add(status);
  void emitError(String error) => _errors.add(error);
}

class FakeSynthesizer implements SpeechSynthesizer {
  final spoken = <String>[];
  double? lastRate;
  int stopCount = 0;
  Object? errorToThrow;

  @override
  Future<void> speak(String text, {required double rate}) async {
    if (errorToThrow != null) throw errorToThrow!;
    spoken.add(text);
    lastRate = rate;
  }

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> dispose() async {}
}

class DelayedConversationStore implements ConversationStore {
  final completer = Completer<void>();
  final saved = <List<ConversationMessage>>[];

  @override
  Future<void> clear() async {}

  @override
  Future<List<ConversationMessage>> load() async => const [];

  @override
  Future<void> save(List<ConversationMessage> messages) async {
    saved.add(messages);
    await completer.future;
  }
}

SharedContextController build(
  FakeRecognizer recognizer,
  FakeSynthesizer speaker,
  ConversationStore store,
  Future<bool> Function() permission,
) =>
    SharedContextController(
      recognizer: recognizer,
      synthesizer: speaker,
      store: store,
      microphonePermission: permission,
    );

void main() {
  setUp(() {
    AppFeedback.enabled = false;
    SharedPreferences.setMockInitialValues({});
  });

  test('speech transcript updates the editable draft', () async {
    final recognizer = FakeRecognizer();
    final controller = build(recognizer, FakeSynthesizer(), InMemoryConversationStore(), () async => true);
    await controller.initialize();
    await controller.startListening();
    recognizer.emit('What is on the table?');
    await pump();
    expect(controller.draft, 'What is on the table?');
    controller.dispose();
  });

  test('confirming preserves the exact user text', () async {
    final recognizer = FakeRecognizer();
    final speaker = FakeSynthesizer();
    final store = InMemoryConversationStore();
    final controller = build(recognizer, speaker, store, () async => true);
    await controller.initialize();
    controller.updateDraft('  Please, do not change this text.  ');
    await controller.confirmDraft(sender: 'blind_user', channel: 'speech');
    expect(controller.messages.single.text, '  Please, do not change this text.  ');
    expect(controller.messages.single.confirmed, isTrue);
    expect((await store.load()).single.text, '  Please, do not change this text.  ');
    controller.dispose();
  });

  test('permission denial prevents listening', () async {
    final recognizer = FakeRecognizer();
    final controller = build(recognizer, FakeSynthesizer(), InMemoryConversationStore(), () async => false);
    await controller.initialize();
    await controller.startListening();
    expect(controller.status, SharedContextStatus.error);
    expect(recognizer.startCount, 0);
    controller.dispose();
  });

  test('speak uses the configured rate, stopSpeaking stops TTS, and error surfaces', () async {
    final speaker = FakeSynthesizer();
    final controller = build(FakeRecognizer(), speaker, InMemoryConversationStore(), () async => true);
    await controller.initialize();
    controller.speechRate = 1.4;
    await controller.speak('Hello');
    expect(speaker.spoken, ['Hello']);
    expect(speaker.lastRate, 1.4);
    expect(controller.isSpeaking, isFalse);

    await controller.stopSpeaking();
    expect(speaker.stopCount, 1);

    speaker.errorToThrow = StateError('TTS offline');
    await controller.speak('Retry');
    expect(controller.errorMessage, contains('Speech output failed'));
    expect(controller.isSpeaking, isFalse);

    controller.updateDraft('Saved message');
    await controller.confirmDraft(sender: 'non_speaking_user', channel: 'text');
    await controller.clearConversation();
    expect(controller.messages, isEmpty);
    controller.dispose();
  });

  test('recognizer statuses notListening and done clear isListening', () async {
    final recognizer = FakeRecognizer();
    final controller = build(recognizer, FakeSynthesizer(), InMemoryConversationStore(), () async => true);
    await controller.initialize();

    await controller.startListening();
    expect(controller.isListening, isTrue);
    recognizer.emitStatus('notListening');
    await pump();
    expect(controller.isListening, isFalse);
    expect(controller.status, SharedContextStatus.idle);

    await controller.startListening();
    expect(controller.isListening, isTrue);
    recognizer.emitStatus('done');
    await pump();
    expect(controller.isListening, isFalse);
    expect(controller.status, SharedContextStatus.idle);
    controller.dispose();
  });

  test('startListening marks unsupported when recognizer cannot initialize and keeps typed draft', () async {
    final recognizer = FakeRecognizer()..available = false;
    final controller = build(recognizer, FakeSynthesizer(), InMemoryConversationStore(), () async => true);
    await controller.initialize();
    expect(controller.status, SharedContextStatus.unsupported);

    controller.updateDraft('Typed note');
    await controller.startListening();
    expect(controller.status, SharedContextStatus.unsupported);
    expect(controller.isListening, isFalse);
    expect(controller.draft, 'Typed note');
    expect(recognizer.startCount, 0);
    controller.dispose();
  });

  test('confirmDraft stops listening, clears draft before save, and blocks double-taps', () async {
    final recognizer = FakeRecognizer();
    final store = DelayedConversationStore();
    final controller = build(recognizer, FakeSynthesizer(), store, () async => true);
    await controller.initialize();
    await controller.startListening();
    recognizer.emit('Double tap test');
    await pump();
    expect(controller.isListening, isTrue);

    final first = controller.confirmDraft(sender: 'blind_user', channel: 'speech');
    final second = controller.confirmDraft(sender: 'blind_user', channel: 'speech');
    await pump();

    expect(controller.isListening, isFalse);
    expect(recognizer.stopCount, 1);
    expect(controller.draft, isEmpty);
    expect(controller.messages.length, 1);

    store.completer.complete();
    await Future.wait([first, second]);
    expect(controller.messages.length, 1);
    expect(store.saved.length, 1);
    controller.dispose();
  });

  test('PreferencesConversationStore persists messages across controller instances via storeLoader', () async {
    final prefs = await SharedPreferences.getInstance();
    final first = SharedContextController(
      recognizer: FakeRecognizer(),
      synthesizer: FakeSynthesizer(),
      storeLoader: () async => PreferencesConversationStore(prefs),
      microphonePermission: () async => true,
    );
    await first.initialize();
    first.updateDraft('Persistent message');
    await first.confirmDraft(sender: 'non_speaking_user', channel: 'text');
    first.dispose();

    final second = SharedContextController(
      recognizer: FakeRecognizer(),
      synthesizer: FakeSynthesizer(),
      storeLoader: () async => PreferencesConversationStore(prefs),
      microphonePermission: () async => true,
    );
    await second.initialize();
    expect(second.messages.length, 1);
    expect(second.messages.single.text, 'Persistent message');
    expect(second.messages.single.channel, 'text');
    await second.clearConversation();
    second.dispose();

    final third = SharedContextController(
      recognizer: FakeRecognizer(),
      synthesizer: FakeSynthesizer(),
      storeLoader: () async => PreferencesConversationStore(prefs),
      microphonePermission: () async => true,
    );
    await third.initialize();
    expect(third.messages, isEmpty);
    third.dispose();
  });

  test('confirmDraft assigns speech, typed, and explicit provenance overrides', () async {
    final store = InMemoryConversationStore();
    final controller = build(
      FakeRecognizer(),
      FakeSynthesizer(),
      store,
      () async => true,
    );
    await controller.initialize();

    controller.updateDraft('Dictated text');
    await controller.confirmDraft(sender: 'blind_user', channel: 'speech');

    controller.updateDraft('Keyboard text');
    await controller.confirmDraft(sender: 'non_speaking_user', channel: 'text');

    controller.updateDraft('Manual note in speech tab');
    await controller.confirmDraft(
      sender: 'blind_user',
      channel: 'speech',
      provenance: 'typed',
    );

    expect(controller.messages.map((m) => m.provenance).toList(), [
      'speech',
      'typed',
      'typed',
    ]);
    expect((await store.load()).length, 3);
    controller.dispose();
  });

  test('editMessage updates text, marks edited, persists, and ignores empty or unknown ids', () async {
    final store = InMemoryConversationStore();
    final controller = build(
      FakeRecognizer(),
      FakeSynthesizer(),
      store,
      () async => true,
    );
    await controller.initialize();
    controller.updateDraft('Original text');
    await controller.confirmDraft(sender: 'blind_user', channel: 'text');
    final id = controller.messages.single.id;

    await controller.editMessage(id, '   ');
    expect(controller.messages.single.text, 'Original text');
    expect(controller.messages.single.edited, isFalse);

    await controller.editMessage('missing-id', 'Ignored');
    expect(controller.messages.single.text, 'Original text');

    await controller.editMessage(id, 'Updated exact text');
    expect(controller.messages.single.text, 'Updated exact text');
    expect(controller.messages.single.edited, isTrue);

    final persisted = await store.load();
    expect(persisted.single.text, 'Updated exact text');
    expect(persisted.single.edited, isTrue);
    controller.dispose();
  });

  test('deleteMessage removes matching message and persists to store', () async {
    final store = InMemoryConversationStore();
    final controller = build(
      FakeRecognizer(),
      FakeSynthesizer(),
      store,
      () async => true,
    );
    await controller.initialize();
    controller.updateDraft('First');
    await controller.confirmDraft(sender: 'blind_user', channel: 'text');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    controller.updateDraft('Second');
    await controller.confirmDraft(sender: 'non_speaking_user', channel: 'text');

    final firstId = controller.messages.first.id;
    await controller.deleteMessage('unknown');
    expect(controller.messages.length, 2);

    await controller.deleteMessage(firstId);
    expect(controller.messages.length, 1);
    expect(controller.messages.single.text, 'Second');
    expect((await store.load()).single.text, 'Second');
    controller.dispose();
  });
}

Future<void> pump() => Future<void>.delayed(Duration.zero);
