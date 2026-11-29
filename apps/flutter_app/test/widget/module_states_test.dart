import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_controller.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_screen.dart';

import '../unit/safepath_controller_test.dart' show FakeCapture, FakeDepthEstimator;

void main() {
  testWidgets('MindPicture states honestly that it is experimental camera detection', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.buildTheme(dark: true),
        home: const Scaffold(body: MindPictureScreen()),
      ),
    ));
    await tester.pump();
    expect(find.text('MindPicture'), findsOneWidget);
    expect(find.text('Experimental — camera objects only'), findsOneWidget);
    expect(
      find.textContaining('does not estimate distance'),
      findsWidgets,
    );
  });

  testWidgets('SafePath runs MiDaS relative-depth scan and maintains strict safety boundaries', (tester) async {
    final controller = SafePathController(
      estimator: FakeDepthEstimator(),
      capture: FakeCapture(),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(dark: true),
          home: Scaffold(body: SafePathScreen(controller: controller)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('SafePath'), findsOneWidget);
    expect(find.text('Experimental — relative depth only'), findsOneWidget);
    expect(
      find.textContaining('Warns about possible stairs or drop-offs'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Scan surroundings'));
    await tester.tap(find.text('Scan surroundings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Ahead / Center'), findsOneWidget);
    expect(find.text('Left relative prominence'), findsOneWidget);
    expect(find.text('Center relative prominence'), findsOneWidget);
    expect(find.text('Right relative prominence'), findsOneWidget);

    await tester.ensureVisible(find.text('How it works'));
    await tester.tap(find.text('How it works'));
    await tester.pumpAndSettle();
    expect(find.text('SafePath relative-depth behaviour'), findsOneWidget);
    expect(find.textContaining('MiDaS v2.1 Small'), findsWidgets);
    controller.dispose();
  });
}
