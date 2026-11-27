import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persistence contract for locally practiced ISL reference signs.
abstract class IslLearningStore {
  Future<Set<String>> loadPracticedIds();
  Future<void> savePracticedIds(Set<String> ids);
  Future<void> clear();
}

/// SharedPreferences-backed store for practiced ISL sign IDs (on-device only).
class PreferencesIslLearningStore implements IslLearningStore {
  PreferencesIslLearningStore(this._preferences);

  final SharedPreferences _preferences;
  static const String storageKey = 'isl_practiced_sign_ids_v1';

  @override
  Future<Set<String>> loadPracticedIds() async {
    final raw = _preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return const <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>{};
      return decoded.whereType<String>().toSet();
    } catch (_) {
      return const <String>{};
    }
  }

  @override
  Future<void> savePracticedIds(Set<String> ids) async {
    final sorted = ids.toList()..sort();
    await _preferences.setString(storageKey, jsonEncode(sorted));
  }

  @override
  Future<void> clear() async {
    await _preferences.remove(storageKey);
  }
}

/// In-memory [IslLearningStore] for unit tests without SharedPreferences.
class InMemoryIslLearningStore implements IslLearningStore {
  Set<String> _ids = const <String>{};

  @override
  Future<Set<String>> loadPracticedIds() async => Set<String>.from(_ids);

  @override
  Future<void> savePracticedIds(Set<String> ids) async {
    _ids = Set<String>.unmodifiable(ids);
  }

  @override
  Future<void> clear() async {
    _ids = const <String>{};
  }
}
