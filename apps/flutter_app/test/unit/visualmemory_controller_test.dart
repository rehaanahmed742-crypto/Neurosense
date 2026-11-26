import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';

import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/features/visualmemory/presentation/visualmemory_controller.dart';

void main() {
  setUp(() => AppFeedback.enabled = false);
  test('observations are stored, searched, deleted and cleared', () async {
    final store = InMemoryObservationStore();
    final controller = VisualMemoryController(store: store);
    await controller.load();

    await controller.add(
      objectName: 'Bottle',
      relativePosition: 'on the table',
      confidence: 0.8,
    );
    await controller.add(
      objectName: 'Keys',
      relativePosition: 'near the door',
      confidence: 0.6,
    );

    expect(controller.visible.length, 2);
    controller.setQuery('bot');
    expect(controller.visible.single.objectName, 'Bottle');
    controller.setQuery('');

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
    controller.dispose();
  });
}
