import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/features/visualmemory/data/observation.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/features/visualmemory/presentation/visualmemory_controller.dart';

class _FailingSaveStore implements ObservationStore {
  @override
  Future<List<Observation>> load() async => const [];

  @override
  Future<void> save(List<Observation> observations) async {
    throw StateError('Disk full');
  }
}

void main() {
  setUp(() {
    AppFeedback.enabled = false;
    SharedPreferences.setMockInitialValues({});
  });

  test('observations are stored newest-first, searched across fields, updated, deleted and cleared', () async {
    final store = InMemoryObservationStore();
    final controller = VisualMemoryController(store: store);
    await controller.load();

    await controller.add(
      objectName: 'Bottle',
      relativePosition: 'on the kitchen table',
      confidence: 0.8,
      note: 'blue cap',
    );
    await controller.add(
      objectName: 'Keys',
      relativePosition: 'near the front door',
      confidence: 0.6,
      note: 'brass keyring',
    );

    expect(controller.visible.length, 2);
    expect(controller.visible.first.objectName, 'Keys');

    // Search by objectName, relativePosition, and note.
    controller.setQuery('bot');
    expect(controller.visible.single.objectName, 'Bottle');
    controller.setQuery('front door');
    expect(controller.visible.single.objectName, 'Keys');
    controller.setQuery('blue cap');
    expect(controller.visible.single.objectName, 'Bottle');
    controller.setQuery('');

    final bottleId = controller.visible.last.id;
    await controller.update(
      id: bottleId,
      objectName: 'Water Bottle',
      relativePosition: 'on the desk',
      confidence: 0.9,
      note: '',
    );
    final updatedBottle = controller.visible.firstWhere((item) => item.id == bottleId);
    expect(updatedBottle.objectName, 'Water Bottle');
    expect(updatedBottle.relativePosition, 'on the desk');
    expect(updatedBottle.confidence, 0.9);
    expect(updatedBottle.note, isNull);

    final id = controller.visible.first.id;
    await controller.remove(id);
    expect(controller.visible.length, 1);
    expect((await store.load()).length, 1);

    await controller.clear();
    expect(controller.isEmpty, isTrue);
    expect(await store.load(), isEmpty);
    controller.dispose();
  });

  test('confidence is clamped and empty names are ignored', () async {
    final controller = VisualMemoryController(store: InMemoryObservationStore());
    await controller.load();
    await controller.add(objectName: '   ', relativePosition: '', confidence: 0.5);
    expect(controller.isEmpty, isTrue);
    await controller.add(objectName: 'Cup', relativePosition: '', confidence: 2.0);
    expect(controller.visible.single.confidence, 1.0);
    await controller.update(
      id: controller.visible.single.id,
      objectName: '   ',
      relativePosition: 'shelf',
      confidence: 0.5,
    );
    expect(controller.visible.single.objectName, 'Cup');
    controller.dispose();
  });

  test('PreferencesObservationStore persists observations across controller restarts', () async {
    final prefs = await SharedPreferences.getInstance();
    final first = VisualMemoryController(
      storeLoader: () async => PreferencesObservationStore(prefs),
    );
    await first.load();
    await first.add(
      objectName: 'Glasses',
      relativePosition: 'beside laptop',
      confidence: 1.0,
      note: 'black case',
    );
    first.dispose();

    final second = VisualMemoryController(
      storeLoader: () async => PreferencesObservationStore(prefs),
    );
    await second.load();
    expect(second.visible.length, 1);
    expect(second.visible.single.objectName, 'Glasses');
    expect(second.visible.single.relativePosition, 'beside laptop');
    expect(second.visible.single.note, 'black case');
    second.dispose();
  });

  test('save failure surfaces errorMessage and rolls back state', () async {
    final controller = VisualMemoryController(store: _FailingSaveStore());
    await controller.load();
    await controller.add(objectName: 'Wallet', relativePosition: 'desk', confidence: 0.8);
    expect(controller.isEmpty, isTrue);
    expect(controller.errorMessage, contains('Could not save observations'));
    controller.dispose();
  });

  test('supports category filtering, sorting, and provenance/sourceModule persistence', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = PreferencesObservationStore(prefs);
    final now = DateTime(2026, 11, 27, 10, 0);
    await store.save([
      Observation(
        id: '1',
        objectName: 'Zebra toy',
        relativePosition: 'shelf',
        confidence: 0.55,
        createdAt: now.subtract(const Duration(hours: 3)),
        category: 'General',
        sourceModule: 'visualmemory',
        provenance: 'user_entered',
      ),
      Observation(
        id: '2',
        objectName: 'Apple',
        relativePosition: 'left side of the image',
        confidence: 0.95,
        createdAt: now.subtract(const Duration(hours: 2)),
        category: 'Vision',
        sourceModule: 'mindpicture',
        provenance: 'user_confirmed',
      ),
      Observation(
        id: '3',
        objectName: 'Dog bark',
        relativePosition: 'outside window',
        confidence: 0.75,
        createdAt: now.subtract(const Duration(hours: 1)),
        category: 'Audio',
        sourceModule: 'biosense',
        provenance: 'ai_generated',
      ),
    ]);

    final controller = VisualMemoryController(
      storeLoader: () async => PreferencesObservationStore(prefs),
    );
    await controller.load();

    // Default sort is newest-first.
    expect(controller.sort, ObservationSort.newest);
    expect(controller.categoryFilter, 'All');
    expect(controller.visible.map((e) => e.objectName).toList(), ['Dog bark', 'Apple', 'Zebra toy']);

    // Confidence sort (highest first).
    controller.setSort(ObservationSort.confidence);
    expect(controller.visible.map((e) => e.objectName).toList(), ['Apple', 'Dog bark', 'Zebra toy']);

    // Alphabetical sort (A-Z).
    controller.setSort(ObservationSort.alphabetical);
    expect(controller.visible.map((e) => e.objectName).toList(), ['Apple', 'Dog bark', 'Zebra toy']);

    // Category filtering.
    controller.setCategoryFilter('Vision');
    expect(controller.visible.single.objectName, 'Apple');
    expect(controller.visible.single.provenance, 'user_confirmed');
    expect(controller.visible.single.sourceModule, 'mindpicture');

    controller.setCategoryFilter('Environment');
    expect(controller.visible, isEmpty);

    controller.setCategoryFilter('All');
    await controller.add(
      objectName: 'Door',
      relativePosition: 'front',
      confidence: 0.88,
      category: 'Environment',
      sourceModule: 'mindpicture',
      provenance: 'ai_generated',
    );
    await controller.update(
      id: '3',
      objectName: 'Dog bark',
      relativePosition: 'outside window',
      confidence: 0.80,
      category: 'Audio',
      provenance: 'user_confirmed',
    );

    // Reload in a fresh controller to verify persistence of category, sourceModule, provenance.
    final reloaded = VisualMemoryController(
      storeLoader: () async => PreferencesObservationStore(prefs),
    );
    await reloaded.load();
    final door = reloaded.visible.firstWhere((e) => e.objectName == 'Door');
    expect(door.category, 'Environment');
    expect(door.sourceModule, 'mindpicture');
    expect(door.provenance, 'ai_generated');

    final dog = reloaded.visible.firstWhere((e) => e.id == '3');
    expect(dog.provenance, 'user_confirmed');
    expect(dog.sourceModule, 'biosense');
    expect(dog.category, 'Audio');

    controller.dispose();
    reloaded.dispose();
  });
}
