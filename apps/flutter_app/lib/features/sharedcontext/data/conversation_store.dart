import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_message.dart';

abstract class ConversationStore {
  Future<List<ConversationMessage>> load();
  Future<void> save(List<ConversationMessage> messages);
  Future<void> clear();
}

class PreferencesConversationStore implements ConversationStore {
  PreferencesConversationStore(this._preferences);

  final SharedPreferences _preferences;
  static const _key = 'shared_context_messages_v1';

  @override
  Future<List<ConversationMessage>> load() async {
    final raw = _preferences.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ConversationMessage.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> save(List<ConversationMessage> messages) async {
    await _preferences.setString(
      _key,
      jsonEncode(messages.map((message) => message.toJson()).toList()),
    );
  }

  @override
  Future<void> clear() => _preferences.remove(_key);
}

class InMemoryConversationStore implements ConversationStore {
  List<ConversationMessage> _messages = const [];

  @override
  Future<List<ConversationMessage>> load() async => _messages;

  @override
  Future<void> save(List<ConversationMessage> messages) async {
    _messages = List.unmodifiable(messages);
  }

  @override
  Future<void> clear() async => _messages = const [];
}
