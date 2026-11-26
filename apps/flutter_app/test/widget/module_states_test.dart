import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/safepath/presentation/safepath_screen.dart';

void main() {
  testWidgets('MindPicture states honestly that it is not implemented', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: MindPictureScreen()),
    ));
    expect(find.text('MindPicture'), findsOneWidget);
    expect(find.text('Not implemented'), findsOneWidget);
    expect(find.text('Why is capture unavailable?'), findsOneWidget);

    await tester.ensureVisible(find.text('Why is capture unavailable?'));
    await tester.tap(find.text('Why is capture unavailable?'));
    await tester.pumpAndSettle();
    expect(find.text('Why MindPicture is inactive'), findsOneWidget);
  });

  testWidgets('SafePath states that detection is under development', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SafePathScreen()),
    ));
    expect(find.text('SafePath'), findsOneWidget);
    expect(find.text('Under development'), findsOneWidget);
    expect(find.text('How it will work'), findsOneWidget);

    await tester.ensureVisible(find.text('How it will work'));
    await tester.tap(find.text('How it will work'));
    await tester.pumpAndSettle();
    expect(find.text('Planned SafePath behaviour'), findsOneWidget);
  });
}
