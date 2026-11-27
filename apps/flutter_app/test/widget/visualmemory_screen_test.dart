import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/feedback.dart';
import 'package:neurosense_x/features/visualmemory/data/observation.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/features/visualmemory/presentation/visualmemory_controller.dart';
import 'package:neurosense_x/features/visualmemory/presentation/visualmemory_screen.dart';

ThemeData _testTheme() => ThemeData(
      useMaterial3: true,
      splashFactory: InkRipple.splashFactory,
    );

void main() {
  setUp(() {
    AppFeedback.enabled = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('empty state shows a single Add observation button', (tester) async {
    final controller = VisualMemoryController(store: InMemoryObservationStore());
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: Scaffold(body: VisualMemoryScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Nothing saved yet'), findsOneWidget);
    expect(find.text('Add observation'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('typing in Object name immediately enables Save without touching slider and preserves 100%', (tester) async {
    final store = InMemoryObservationStore();
    await store.save([
      Observation(
        id: '1',
        objectName: 'Keys',
        relativePosition: 'on hook',
        confidence: 1.0,
        createdAt: DateTime.now(),
      ),
    ]);
    final controller = VisualMemoryController(store: store);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: Scaffold(body: VisualMemoryScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Test adding: typing into Object name enables Save immediately without touching slider.
    await tester.tap(find.text('Add observation'));
    await tester.pumpAndSettle();

    FilledButton saveButton() => tester.widget<FilledButton>(
          find.ancestor(
            of: find.text('Save observation'),
            matching: find.byType(FilledButton),
          ),
        );

    expect(saveButton().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Object name'), 'Bottle');
    await tester.pump();
    expect(saveButton().onPressed, isNotNull);

    await tester.tap(find.text('Save observation'));
    await tester.pumpAndSettle();
    expect(controller.visible.first.objectName, 'Bottle');
    expect(controller.visible.first.confidence, 0.7);

    // Test editing an observation with 100% confidence without touching slider preserves 100%.
    await tester.tap(find.byTooltip('Edit Keys'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Object name'), 'House Keys');
    await tester.pump();
    await tester.tap(find.text('Save observation'));
    await tester.pumpAndSettle();

    final edited = controller.visible.firstWhere((item) => item.id == '1');
    expect(edited.objectName, 'House Keys');
    expect(edited.confidence, 1.0);
    expect(find.textContaining('100%'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('add, inline validation, edit, search with clear, and delete work end to end', (tester) async {
    final controller = VisualMemoryController(store: InMemoryObservationStore());
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: Scaffold(body: VisualMemoryScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add observation'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Object name'), '   ');
    await tester.pump();
    expect(find.text('Object name is required'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Object name'), 'Backpack');
    await tester.enterText(find.widgetWithText(TextField, 'Last relative position'), 'by the sofa');
    await tester.enterText(find.widgetWithText(TextField, 'Note (optional)'), 'contains charger');
    await tester.pump();
    await tester.tap(find.text('Save observation'));
    await tester.pumpAndSettle();

    expect(find.text('Backpack'), findsOneWidget);
    expect(find.textContaining('by the sofa'), findsOneWidget);
    expect(find.text('contains charger'), findsOneWidget);
    expect(find.textContaining('Just now'), findsOneWidget);

    // Search by note, then clear search with X icon button.
    await tester.enterText(find.widgetWithText(TextField, 'Search observations'), 'charger');
    await tester.pump();
    expect(find.text('Backpack'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Search observations'), 'missing');
    await tester.pump();
    expect(find.text('No matching observations'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Backpack'), findsOneWidget);

    // Delete observation via confirmation dialog.
    await tester.tap(find.byTooltip('Delete Backpack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing saved yet'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('bottom sheet respects keyboard viewInsets and keeps Save button visible', (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });

    final controller = VisualMemoryController(store: InMemoryObservationStore());
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: Scaffold(body: VisualMemoryScreen(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Add observation'));
    await tester.tap(find.text('Add observation'));
    await tester.pumpAndSettle();

    // Simulate the soft keyboard opening once the sheet field is focused.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();

    final saveFinder = find.text('Save observation');
    expect(saveFinder, findsOneWidget);
    await tester.ensureVisible(saveFinder);
    await tester.pumpAndSettle();
    final saveRect = tester.getRect(saveFinder);
    // Must stay above the 300px keyboard (bottom <= 700 - 300 = 400).
    expect(saveRect.bottom, lessThanOrEqualTo(400));
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('persists observations across screen rebuilds with SharedPreferences', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: VisualMemoryScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add observation'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Object name'), 'Umbrella');
    await tester.enterText(find.widgetWithText(TextField, 'Last relative position'), 'hallway stand');
    await tester.pump();
    await tester.tap(find.text('Save observation'));
    await tester.pumpAndSettle();

    expect(find.text('Umbrella'), findsOneWidget);

    // Unmount and recreate VisualMemoryScreen to verify persistence.
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: VisualMemoryScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Umbrella'), findsOneWidget);
    expect(find.textContaining('hallway stand'), findsOneWidget);
  });
}
