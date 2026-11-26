import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'observation.dart';

abstract class ObservationStore {
  Future<List<Observation>> load();
  Future<void> save(List<Observation> observations);
}

class PreferencesObservationStore implements ObservationStore {
  PreferencesObservationStore(this._preferences);

  final SharedPreferences _preferences;
  static const _key = 'visual_memory_observations_v1';

  @override
  Future<List<Observation>> load() async {
    final raw = _preferences.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(Observation.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> save(List<Observation> observations) => _preferences.setString(
        _key,
        jsonEncode(observations.map((observation) => observation.toJson()).toList()),
      );
}

class InMemoryObservationStore implements ObservationStore {
  List<Observation> _items = const [];

  @override
  Future<List<Observation>> load() async => _items;

  @override
  Future<void> save(List<Observation> observations) async {
    _items = List.unmodifiable(observations);
  }
}
