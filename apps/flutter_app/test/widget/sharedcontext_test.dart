import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_controller.dart';
import 'package:neurosense_x/features/sharedcontext/presentation/sharedcontext_screen.dart';

ThemeData _testTheme() => ThemeData(
      useMaterial3: true,
      splashFactory: InkRipple.splashFactory,
    );

class _Recognizer implements SpeechRecognizer {
  final _results = StreamController<SpeechEvent>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();

  bool available = true;
  int stopCount = 0;

  @override
  Future<bool> initialize() async => available;

  @override
  bool get isAvailable => available;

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
  Future<void> stop() async => stopCount++;

  @override
  Future<void> dispose() async {
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }
}

class _Speaker implements SpeechSynthesizer {
  final spoken = <String>[];

  @override
  Future<void> speak(String text, {required double rate}) async {
    spoken.add(text);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() {
    AppFeedback.enabled = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SharedContext shows transcript, controls and empty conversation', (tester) async {
    final controller = SharedContextController(
      recognizer: _Recognizer(),
      synthesizer: _Speaker(),
      store: InMemoryConversationStore(),
      microphonePermission: () async => true,
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: _testTheme(),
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

  testWidgets('SegmentedButton switches between Speech and Text and stops active listening', (tester) async {
    final recognizer = _Recognizer();
    final controller = SharedContextController(
      recognizer: recognizer,
      synthesizer: _Speaker(),
      store: InMemoryConversationStore(),
      microphonePermission: () async => true,
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: _testTheme(),
        home: Scaffold(body: SharedContextScreen(controller: controller)),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start listening'));
    await tester.pump();
    expect(controller.isListening, isTrue);

    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();

    expect(controller.isListening, isFalse);
    expect(recognizer.stopCount, 1);
    expect(find.text('Start listening'), findsNothing);
    expect(find.text('Send'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('Text mode keyboard Send action confirms draft and clears composer', (tester) async {
    final controller = SharedContextController(
      recognizer: _Recognizer(),
      synthesizer: _Speaker(),
      store: InMemoryConversationStore(),
      microphonePermission: () async => true,
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: _testTheme(),
        home: Scaffold(body: SharedContextScreen(controller: controller)),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Hello via keyboard');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    expect(controller.messages.length, 1);
    expect(controller.messages.single.text, 'Hello via keyboard');
    expect(controller.messages.single.channel, 'text');
    expect(controller.draft, isEmpty);
    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('Hello via keyboard')),
      findsOneWidget,
    );
    controller.dispose();
  });

  testWidgets('unsupported STT keeps Text mode, TTS, and Conversation usable with dismissible banner', (tester) async {
    final recognizer = _Recognizer()..available = false;
    final speaker = _Speaker();
    final controller = SharedContextController(
      recognizer: recognizer,
      synthesizer: speaker,
      store: InMemoryConversationStore(),
      microphonePermission: () async => true,
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: _testTheme(),
        home: Scaffold(body: SharedContextScreen(controller: controller)),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Speech recognition unavailable'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byTooltip('Dismiss notice'));
    await tester.pump();
    expect(find.text('Speech recognition unavailable'), findsNothing);

    await tester.tap(find.text('Text'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Works without STT');
    await tester.pump();

    await tester.tap(find.text('Speak draft'));
    await tester.pump();
    expect(speaker.spoken, ['Works without STT']);

    await tester.ensureVisible(find.text('Send'));
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('Works without STT')),
      findsOneWidget,
    );
    controller.dispose();
  });

  testWidgets('persists conversation across navigation/rebuild using PreferencesConversationStore', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: SharedContextScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Text'));
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Saved across route change');
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('Saved across route change')),
      findsOneWidget,
    );

    // Simulate navigating away and coming back with a brand-new SharedContextScreen.
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: SharedContextScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('Saved across route change')),
      findsOneWidget,
    );
  });
}
