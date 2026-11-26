import 'package:flutter/foundation.dart';

import '../../../core/accessibility/feedback.dart';
import '../data/observation.dart';
import '../data/observation_store.dart';

class VisualMemoryController extends ChangeNotifier {
  VisualMemoryController({ObservationStore? store}) : _store = store ?? InMemoryObservationStore();

  final ObservationStore _store;
  List<Observation> _all = const [];
  String _query = '';
  String? errorMessage;

  List<Observation> get visible {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _all;
    return _all.where((item) => item.objectName.toLowerCase().contains(query)).toList();
  }

  bool get isEmpty => _all.isEmpty;

  Future<void> load() async {
    try {
      _all = await _store.load();
      errorMessage = null;
    } catch (error) {
      errorMessage = 'Could not load observations: $error';
    }
    notifyListeners();
  }

  void setQuery(String query) {
    _query = query;
    notifyListeners();
  }

  Future<void> add({
    required String objectName,
    required String relativePosition,
    required double confidence,
    String? note,
  }) async {
    final name = objectName.trim();
    if (name.isEmpty) return;
    final cleanedNote = note?.trim();
    final observation = Observation(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      objectName: name,
      relativePosition: relativePosition.trim(),
      confidence: confidence.clamp(0.0, 1.0),
      createdAt: DateTime.now(),
      note: (cleanedNote == null || cleanedNote.isEmpty) ? null : cleanedNote,
    );
    final updated = List<Observation>.from(_all)..add(observation);
    _all = List.unmodifiable(updated);
    await _store.save(_all);
    AppFeedback.selection();
    notifyListeners();
  }

  Future<void> remove(String id) async {
    _all = List.unmodifiable(_all.where((item) => item.id != id));
    await _store.save(_all);
    notifyListeners();
  }

  Future<void> clear() async {
    _all = const [];
    _query = '';
    await _store.save(_all);
    notifyListeners();
  }
}
