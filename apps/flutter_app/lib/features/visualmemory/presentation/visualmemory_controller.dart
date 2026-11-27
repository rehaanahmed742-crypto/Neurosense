import 'package:flutter/foundation.dart';

import '../../../core/accessibility/feedback.dart';
import '../data/observation.dart';
import '../data/observation_store.dart';

class VisualMemoryController extends ChangeNotifier {
  VisualMemoryController({
    ObservationStore? store,
    Future<ObservationStore> Function()? storeLoader,
  })  : _store = store,
        _storeLoader = storeLoader;

  ObservationStore? _store;
  final Future<ObservationStore> Function()? _storeLoader;
  List<Observation> _all = const [];
  String _query = '';
  String? errorMessage;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<ObservationStore> _resolveStore() async {
    if (_store != null) return _store!;
    if (_storeLoader != null) {
      return _store = await _storeLoader();
    }
    return _store = InMemoryObservationStore();
  }

  List<Observation> get visible {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _all;
    return _all.where((item) {
      return item.objectName.toLowerCase().contains(query) ||
          item.relativePosition.toLowerCase().contains(query) ||
          (item.note?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  bool get isEmpty => _all.isEmpty;

  Future<void> load() async {
    try {
      final store = await _resolveStore();
      final loaded = List<Observation>.from(await store.load())
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (_disposed) return;
      _all = List.unmodifiable(loaded);
      errorMessage = null;
    } catch (error) {
      if (_disposed) return;
      errorMessage = 'Could not load observations: $error';
    }
    _notify();
  }

  void setQuery(String query) {
    _query = query;
    _notify();
  }

  Future<void> _saveAndUpdate(List<Observation> next, {bool feedback = false}) async {
    final previous = _all;
    _all = List.unmodifiable(next);
    errorMessage = null;
    _notify();
    try {
      final store = await _resolveStore();
      await store.save(_all);
      if (feedback) AppFeedback.selection();
    } catch (error) {
      if (_disposed) return;
      _all = previous;
      errorMessage = 'Could not save observations: $error';
      _notify();
    }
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
    await _saveAndUpdate([observation, ..._all], feedback: true);
  }

  Future<void> update({
    required String id,
    required String objectName,
    required String relativePosition,
    required double confidence,
    String? note,
  }) async {
    final name = objectName.trim();
    if (name.isEmpty) return;
    final index = _all.indexWhere((item) => item.id == id);
    if (index == -1) return;
    final cleanedNote = note?.trim();
    final updatedItem = _all[index].copyWith(
      objectName: name,
      relativePosition: relativePosition.trim(),
      confidence: confidence.clamp(0.0, 1.0),
      note: (cleanedNote == null || cleanedNote.isEmpty) ? null : cleanedNote,
    );
    final updated = List<Observation>.from(_all);
    updated[index] = updatedItem;
    await _saveAndUpdate(updated, feedback: true);
  }

  Future<void> remove(String id) async {
    final updated = _all.where((item) => item.id != id).toList(growable: false);
    await _saveAndUpdate(updated);
  }

  Future<void> clear() async {
    _query = '';
    await _saveAndUpdate(const []);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
