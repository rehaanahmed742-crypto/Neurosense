import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/routing/app_router.dart';
import 'package:neurosense_x/shared/widgets/app_shell.dart';

void main() {
  test('every route maps to exactly one destination and the correct bottom item', () {
    for (final destination in AppNavigation.destinations) {
      final index = AppNavigation.selectedIndex(destination.path);
      expect(AppNavigation.destinations[index].path, destination.path);
      final bottom = AppNavigation.bottomIndex(destination.path);
      if (AppNavigation.primaryMobilePaths.contains(destination.path)) {
        expect(bottom, AppNavigation.primaryMobilePaths.indexOf(destination.path));
      } else {
        expect(bottom, 4, reason: '${destination.path} must select More');
      }
    }
  });

  testWidgets('secondary routes select More, not Dashboard', (tester) async {
    const path = AppRoutes.safePath;
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 400,
        height: 800,
        child: AppShell(
          currentPath: path,
          selectedIndex: AppNavigation.selectedIndex(path),
          child: const Text('body'),
        ),
      ),
    ));

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.selectedIndex, 4);
    expect(find.text('body'), findsOneWidget);
  });

  testWidgets('More sheet lists all nine destinations', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 400,
        height: 800,
        child: AppShell(
          currentPath: AppRoutes.visualMemory,
          selectedIndex: AppNavigation.selectedIndex(AppRoutes.visualMemory),
          child: const Text('body'),
        ),
      ),
    ));

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();

    for (final destination in AppNavigation.destinations) {
      expect(find.text(destination.label), findsWidgets);
    }
  });
}
