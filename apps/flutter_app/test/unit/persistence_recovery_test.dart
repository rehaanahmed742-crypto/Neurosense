import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/features/gesturemind/data/isl_learning_store.dart';
import 'package:neurosense_x/features/sharedcontext/data/conversation_store.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';

void main() {
  test('Preferences stores recover safely from corrupted JSON without throwing', () async {
    SharedPreferences.setMockInitialValues({
      'visual_memory_observations_v1': '{corrupted_json',
      'shared_context_messages_v1': 'not-a-list',
      'isl_practiced_sign_ids_v1': '{"bad": true}',
    });
    final prefs = await SharedPreferences.getInstance();

    expect(await PreferencesObservationStore(prefs).load(), isEmpty);
    expect(await PreferencesConversationStore(prefs).load(), isEmpty);
    expect(await PreferencesIslLearningStore(prefs).loadPracticedIds(), isEmpty);
  });

  test('Legacy Observation and ConversationMessage JSON migrate cleanly with safe defaults', () async {
    SharedPreferences.setMockInitialValues({
      'visual_memory_observations_v1': jsonEncode([
        {
          'id': 'legacy-obs-1',
          'objectName': 'Keys',
          'relativePosition': 'by door',
          'confidence': 0.85,
          'createdAt': '2026-11-27T10:00:00.000Z',
        },
      ]),
      'shared_context_messages_v1': jsonEncode([
        {
          'id': 'legacy-msg-1',
          'text': 'Good morning',
          'sender': 'blind_user',
          'channel': 'speech',
          'createdAt': '2026-11-27T10:05:00.000Z',
        },
      ]),
    });
    final prefs = await SharedPreferences.getInstance();

    final observations = await PreferencesObservationStore(prefs).load();
    expect(observations.length, 1);
    expect(observations.first.category, 'General');
    expect(observations.first.sourceModule, 'visualmemory');
    expect(observations.first.provenance, 'user_entered');

    final messages = await PreferencesConversationStore(prefs).load();
    expect(messages.length, 1);
    expect(messages.first.provenance, 'speech');
    expect(messages.first.edited, isFalse);
  });
}
