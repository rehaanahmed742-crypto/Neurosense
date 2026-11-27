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
}
