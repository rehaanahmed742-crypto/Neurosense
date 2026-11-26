import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';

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
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }

  void emit(String text) => _results.add(SpeechEvent(text: text, finalResult: true));
}

class FakeSynthesizer implements SpeechSynthesizer {
  final spoken = <String>[];
  double? lastRate;

  @override
  Future<void> speak(String text, {required double rate}) async {
    spoken.add(text);
    lastRate = rate;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

SharedContextController build(FakeRecognizer recognizer, FakeSynthesizer speaker,
        ConversationStore store, Future<bool> Function() permission) =>
    SharedContextController(
      recognizer: recognizer,
      synthesizer: speaker,
      store: store,
      microphonePermission: permission,
    );

void main() {
  setUp(() => AppFeedback.enabled = false);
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

  test('speak uses the configured rate and clear removes history', () async {
    final speaker = FakeSynthesizer();
    final controller = build(FakeRecognizer(), speaker, InMemoryConversationStore(), () async => true);
    await controller.initialize();
    controller.speechRate = 1.4;
    await controller.speak('Hello');
    expect(speaker.spoken, ['Hello']);
    expect(speaker.lastRate, 1.4);
    controller.updateDraft('Saved message');
    await controller.confirmDraft(sender: 'non_speaking_user', channel: 'text');
    await controller.clearConversation();
    expect(controller.messages, isEmpty);
    controller.dispose();
  });
}

Future<void> pump() => Future<void>.delayed(Duration.zero);
