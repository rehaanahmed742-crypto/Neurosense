import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_screen.dart';

void main() {
  testWidgets('MindPicture states honestly that it is experimental camera detection', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(dark: true),
      home: const Scaffold(body: MindPictureScreen()),
    ));
    await tester.pump();
    expect(find.text('MindPicture'), findsOneWidget);
    expect(find.text('Experimental — camera objects only'), findsOneWidget);
    expect(
      find.textContaining('does not estimate distance'),
      findsWidgets,
    );
  });

  testWidgets('SafePath separates implemented vs planned and makes no distance/collision claims', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(dark: true),
      home: const Scaffold(body: SafePathScreen()),
    ));
    expect(find.text('SafePath'), findsOneWidget);
    expect(find.text('Under development'), findsOneWidget);
    expect(find.text('Implemented in this build'), findsOneWidget);
    expect(find.text('Planned (requires a validated depth model)'), findsOneWidget);
    expect(
      find.textContaining('does not perform live obstacle detection, distance measurement, or collision prevention'),
      findsWidgets,
    );
    expect(find.textContaining('MindPicture'), findsOneWidget);
    expect(find.text('How it will work'), findsOneWidget);

    await tester.ensureVisible(find.text('How it will work'));
    await tester.tap(find.text('How it will work'));
    await tester.pumpAndSettle();
    expect(find.text('Planned SafePath behaviour'), findsOneWidget);
    expect(find.textContaining('validated depth model'), findsWidgets);
  });
}
