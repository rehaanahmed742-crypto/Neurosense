import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/events/app_event.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppEvent toJson serializes all fields cleanly', () {
    final ts = DateTime.utc(2026, 11, 27, 10, 30, 0);
    final event = AppEvent(
      id: 'evt-1',
      sourceModule: 'gesturemind',
      timestamp: ts,
      eventType: 'gesture_confirmed',
      summary: 'Confirmed gesture palm',
      modelVersion: 'hagridv2-singlehand-mlp-v1',
      label: 'palm',
      confidence: 0.94,
      uncertain: false,
      userConfirmed: true,
      metadata: const {'hands': 1},
    );

    final json = event.toJson();
    expect(json['id'], 'evt-1');
    expect(json['sourceModule'], 'gesturemind');
    expect(json['timestamp'], ts.toIso8601String());
    expect(json['eventType'], 'gesture_confirmed');
    expect(json['summary'], 'Confirmed gesture palm');
    expect(json['modelVersion'], 'hagridv2-singlehand-mlp-v1');
    expect(json['label'], 'palm');
    expect(json['confidence'], 0.94);
    expect(json['uncertain'], isFalse);
    expect(json['userConfirmed'], isTrue);
    expect(json['metadata'], {'hands': 1});
  });

  test('AppEventLogNotifier keeps newest-first and enforces max 50 cap', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(appEventLogProvider.notifier);
    expect(container.read(appEventLogProvider), isEmpty);

    for (var i = 0; i < 60; i++) {
      notifier.record(
        AppEvent(
          id: 'id-$i',
          sourceModule: 'mindpicture',
          timestamp: DateTime.utc(2026, 11, 27, 10, 0, i),
          eventType: 'detection',
          summary: 'Event $i',
        ),
      );
    }

    final events = container.read(appEventLogProvider);
    expect(events.length, AppEventLogNotifier.maxEvents);
    expect(events.length, 50);
    expect(events.first.id, 'id-59');
    expect(events.last.id, 'id-10');

    notifier.clear();
    expect(container.read(appEventLogProvider), isEmpty);
  });

  testWidgets('saveConfirmedObservation persists observation and records AppEvent', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPreferencesProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    await saveConfirmedObservation(
      capturedRef,
      objectName: '  water bottle  ',
      relativePosition: '  front right  ',
      confidence: 1.5,
      sourceModule: 'mindpicture',
      modelVersion: 'efficientdet-lite0-fp32-v1',
      note: 'on wooden table',
    );

    final observations = await PreferencesObservationStore(prefs).load();
    expect(observations.length, 1);
    expect(observations.first.objectName, 'water bottle');
    expect(observations.first.relativePosition, 'front right');
    expect(observations.first.confidence, 1.0);
    expect(observations.first.sourceModule, 'mindpicture');
    expect(observations.first.provenance, 'user_confirmed');
    expect(observations.first.note, 'on wooden table');

    final events = capturedRef.read(appEventLogProvider);
    expect(events.length, 1);
    expect(events.first.eventType, 'observation_saved');
    expect(events.first.sourceModule, 'mindpicture');
    expect(events.first.modelVersion, 'efficientdet-lite0-fp32-v1');
    expect(events.first.label, 'water bottle');
    expect(events.first.userConfirmed, isTrue);

    // Blank names are ignored.
    await saveConfirmedObservation(
      capturedRef,
      objectName: '   ',
      relativePosition: 'center',
      confidence: 0.8,
      sourceModule: 'mindpicture',
    );
    expect((await PreferencesObservationStore(prefs).load()).length, 1);
    expect(capturedRef.read(appEventLogProvider).length, 1);
  });

  testWidgets('handoffIslTextToSharedContext persists message and records AppEvent', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialPreferencesProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    await handoffIslTextToSharedContext(
      capturedRef,
      text: '  HELLO WORLD  ',
      modelVersion: 'isl-bimanual-mlp-v1',
    );

    final messages = await PreferencesConversationStore(prefs).load();
    expect(messages.length, 1);
    expect(messages.first.text, 'HELLO WORLD');
    expect(messages.first.sender, 'non_speaking_user');
    expect(messages.first.channel, 'isl');
    expect(messages.first.provenance, 'isl_confirmed');

    final events = capturedRef.read(appEventLogProvider);
    expect(events.length, 1);
    expect(events.first.sourceModule, 'isl');
    expect(events.first.eventType, 'isl_handoff');
    expect(events.first.modelVersion, 'isl-bimanual-mlp-v1');
    expect(events.first.label, 'HELLO WORLD');
    expect(events.first.userConfirmed, isTrue);

    // Blank text is ignored.
    await handoffIslTextToSharedContext(capturedRef, text: '   ');
    expect((await PreferencesConversationStore(prefs).load()).length, 1);
    expect(capturedRef.read(appEventLogProvider).length, 1);
  });
}
