import 'package:flutter/foundation.dart';

import '../../../core/accessibility/feedback.dart';
import '../data/observation.dart';
import '../data/observation_store.dart';

enum ObservationSort { newest, confidence, alphabetical }

const List<String> observationCategories = [
  'General',
  'Vision',
  'Audio',
  'Environment',
];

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
  String _categoryFilter = 'All';
  ObservationSort _sort = ObservationSort.newest;
  String? errorMessage;
  bool _disposed = false;

  String get categoryFilter => _categoryFilter;
  ObservationSort get sort => _sort;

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
    final filter = _categoryFilter.toLowerCase();
    final filtered = _all.where((item) {
      if (filter != 'all' && item.category.toLowerCase() != filter) {
        return false;
      }
      if (query.isEmpty) return true;
      return item.objectName.toLowerCase().contains(query) ||
          item.relativePosition.toLowerCase().contains(query) ||
          (item.note?.toLowerCase().contains(query) ?? false);
    }).toList();

    switch (_sort) {
      case ObservationSort.newest:
        filtered.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case ObservationSort.confidence:
        filtered.sort((a, b) {
          final cmp = b.confidence.compareTo(a.confidence);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
      case ObservationSort.alphabetical:
        filtered.sort((a, b) {
          final cmp = a.objectName.toLowerCase().compareTo(b.objectName.toLowerCase());
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
    }
    return List.unmodifiable(filtered);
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

  void setCategoryFilter(String category) {
    _categoryFilter = category;
    _notify();
  }

  void setSort(ObservationSort sort) {
    _sort = sort;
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

  static String _normalizeProvenance(String value) => switch (value) {
        'ai_generated' || 'user_confirmed' || 'user_entered' => value,
        _ => 'user_entered',
      };

  String _nextId() {
    var micros = DateTime.now().microsecondsSinceEpoch;
    while (_all.any((item) => item.id == micros.toString())) {
      micros++;
    }
    return micros.toString();
  }

  Future<void> add({
    required String objectName,
    required String relativePosition,
    required double confidence,
    String? note,
    String category = 'General',
    String sourceModule = 'visualmemory',
    String provenance = 'user_entered',
  }) async {
    final name = objectName.trim();
    if (name.isEmpty) return;
    final cleanedNote = note?.trim();
    final cleanedCategory = category.trim();
    final cleanedSource = sourceModule.trim();
    final observation = Observation(
      id: _nextId(),
      objectName: name,
      relativePosition: relativePosition.trim(),
      confidence: confidence.clamp(0.0, 1.0),
      createdAt: DateTime.now(),
      note: (cleanedNote == null || cleanedNote.isEmpty) ? null : cleanedNote,
      category: cleanedCategory.isEmpty ? 'General' : cleanedCategory,
      sourceModule: cleanedSource.isEmpty ? 'visualmemory' : cleanedSource,
      provenance: _normalizeProvenance(provenance),
    );
    await _saveAndUpdate([observation, ..._all], feedback: true);
  }

  Future<void> update({
    required String id,
    required String objectName,
    required String relativePosition,
    required double confidence,
    String? note,
    String? category,
    String? sourceModule,
    String? provenance,
  }) async {
    final name = objectName.trim();
    if (name.isEmpty) return;
    final index = _all.indexWhere((item) => item.id == id);
    if (index == -1) return;
    final cleanedNote = note?.trim();
    final existing = _all[index];
    final cleanedCategory = category?.trim();
    final cleanedSource = sourceModule?.trim();
    final updatedItem = existing.copyWith(
      objectName: name,
      relativePosition: relativePosition.trim(),
      confidence: confidence.clamp(0.0, 1.0),
      note: (cleanedNote == null || cleanedNote.isEmpty) ? null : cleanedNote,
      category: (cleanedCategory == null || cleanedCategory.isEmpty)
          ? existing.category
          : cleanedCategory,
      sourceModule: (cleanedSource == null || cleanedSource.isEmpty)
          ? existing.sourceModule
          : cleanedSource,
      provenance: provenance == null
          ? existing.provenance
          : _normalizeProvenance(provenance),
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
    _categoryFilter = 'All';
    await _saveAndUpdate(const []);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
