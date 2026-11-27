import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/routing/app_router.dart';
import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/shared/widgets/app_shell.dart';

Future<void> _settleAsync(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('every route maps to exactly one destination and the correct bottom item', () {
    for (final destination in AppNavigation.destinations) {
      final index = AppNavigation.selectedIndex(destination.path);
      expect(AppNavigation.destinations[index].path, destination.path);
      final bottom = AppNavigation.bottomIndex(destination.path);
      if (AppNavigation.primaryMobilePaths.contains(destination.path)) {
        expect(bottom, isIn([0, 1, 2, 3]));
      } else {
        expect(bottom, 4, reason: '${destination.path} must select More');
      }
    }
  });

  testWidgets('secondary routes select More, not Dashboard, and protect SafeArea', (tester) async {
    const path = AppRoutes.safePath;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            padding: EdgeInsets.only(top: 44, bottom: 24),
          ),
          child: AppShell(
            currentPath: path,
            selectedIndex: AppNavigation.selectedIndex(path),
            child: const Align(
              alignment: Alignment.topLeft,
              child: Text('body-content'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final topLeft = tester.getTopLeft(find.text('body-content'));
    expect(topLeft.dy, greaterThanOrEqualTo(44));

    final semantics = tester.ensureSemantics();
    final moreNode = tester.getSemantics(find.bySemanticsLabel('More'));
    expect(moreNode.flagsCollection.isSelected, Tristate.isTrue);
    semantics.dispose();
  });

  testWidgets('More sheet lists all nine destinations', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: SizedBox(
          width: 400,
          height: 800,
          child: AppShell(
            currentPath: AppRoutes.visualMemory,
            selectedIndex: AppNavigation.selectedIndex(AppRoutes.visualMemory),
            child: const Text('body'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();

    for (final destination in AppNavigation.destinations) {
      expect(find.text(destination.label), findsWidgets);
    }
  });

  testWidgets('wide screens render NavigationRail without overflow', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: AppShell(
          currentPath: AppRoutes.researchLab,
          selectedIndex: AppNavigation.selectedIndex(AppRoutes.researchLab),
          child: const Text('desktop-body'),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('desktop-body'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GoRouter navigates across primary bottom tabs and updates selection', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer(
      overrides: [
        permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.granted),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.buildTheme(dark: true),
          routerConfig: container.read(routerProvider),
        ),
      ),
    );
    await _settleAsync(tester);

    expect(container.read(routerProvider).state.uri.path, AppRoutes.dashboard);

    // Tap center Speak button -> navigates to SharedContext and highlights index 2.
    await tester.tap(find.bySemanticsLabel('Open SharedContext speech and text conversation'));
    await _settleAsync(tester);
    expect(container.read(routerProvider).state.uri.path, AppRoutes.sharedContext);

    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('Open SharedContext speech and text conversation'))
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );
    semantics.dispose();

    // Tap Gesture tab -> renders GestureMind cleanly without crash.
    await tester.tap(find.bySemanticsLabel('GestureMind'));
    await _settleAsync(tester);
    expect(container.read(routerProvider).state.uri.path, AppRoutes.gestureMind);
    expect(find.text('GestureMind'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
