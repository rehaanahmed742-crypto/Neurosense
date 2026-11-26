import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_controller.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_screen.dart';

class _Recognizer implements SpeechRecognizer {
  final _results = StreamController<SpeechEvent>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();

  @override
  Future<bool> initialize() async => true;

  @override
  bool get isAvailable => true;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Stream<SpeechEvent> get results => _results.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Stream<String> get statuses => _statuses.stream;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }
}

class _Speaker implements SpeechSynthesizer {
  @override
  Future<void> speak(String text, {required double rate}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('SharedContext shows transcript, controls and empty conversation', (tester) async {
    final controller = SharedContextController(
      recognizer: _Recognizer(),
      synthesizer: _Speaker(),
      store: InMemoryConversationStore(),
      microphonePermission: () async => true,
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(body: SharedContextScreen(controller: controller)),
      ),
    ));
    await controller.initialize();
    await tester.pump();

    expect(find.text('SharedContext'), findsWidgets);
    expect(find.text('No messages yet'), findsOneWidget);
    expect(find.text('Start listening'), findsWidgets);
    expect(find.text('Confirm & add'), findsWidgets);
    expect(find.text('Speak draft'), findsWidgets);
    controller.dispose();
  });
}
