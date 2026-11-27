import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/core/theme/app_tokens.dart';
import 'package:neurosense_x/shared/widgets/accessible_controls.dart';
import 'package:neurosense_x/shared/widgets/app_button.dart';
import 'package:neurosense_x/shared/widgets/app_card.dart';
import 'package:neurosense_x/shared/widgets/confidence_meter.dart';
import 'package:neurosense_x/shared/widgets/status_pill.dart';
import 'package:neurosense_x/shared/widgets/state_view.dart';

Widget _harness(Widget child, {bool dark = true, bool highContrast = false}) {
  return MaterialApp(
    theme: AppTheme.buildTheme(dark: dark, highContrast: highContrast, scale: 1.0),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  test('tokens provide dark, light and high-contrast palettes', () {
    expect(AppTokens.dark.isDark, isTrue);
    expect(AppTokens.light.isDark, isFalse);
    expect(AppTokens.highContrast(AppTokens.dark).divider, Colors.white);
    expect(AppTokens.minTouchTarget, greaterThanOrEqualTo(48));
    expect(AppTheme.buildTheme(dark: true).useMaterial3, isTrue);
    expect(AppTheme.buildTheme(dark: false, highContrast: true).useMaterial3, isTrue);
  });

  testWidgets('card theme uses the dark surface token', (tester) async {
    Color? cardColour;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(dark: true),
      home: Builder(
        builder: (context) {
          cardColour = CardTheme.of(context).color;
          return const SizedBox.shrink();
        },
      ),
    ));
    expect(cardColour, AppTokens.dark.surface);
  });

  testWidgets('buttons and icon actions expose labels and 48px targets', (tester) async {
    await tester.pumpWidget(_harness(Column(
      children: [
        const PrimaryAction(label: 'Primary action', icon: Icons.play_arrow),
        const SecondaryAction(label: 'Secondary action', icon: Icons.refresh),
        IconAction(icon: Icons.cameraswitch, label: 'Switch camera', onPressed: () {}),
      ],
    )));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Primary action')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Secondary action')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Switch camera')), findsWidgets);
    final size = tester.getSize(find.byType(IconAction));
    expect(size.width, greaterThanOrEqualTo(AppTokens.minTouchTarget));
    expect(size.height, greaterThanOrEqualTo(AppTokens.minTouchTarget));
    semantics.dispose();
  });

  testWidgets('status, confidence and metric widgets are labelled', (tester) async {
    await tester.pumpWidget(_harness(const Column(
      children: [
        StatusPill(label: 'Model ready', tone: StatusTone.success),
        ConfidenceMeter(value: 0.42, uncertain: true),
        MetricText(label: 'Test accuracy', value: '93.90', unit: '%'),
      ],
    )));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Status: Model ready')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp(r'Confidence 42\.0 percent')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp(r'Test accuracy 93\.90')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('state views expose loading, empty and error semantics', (tester) async {
    await tester.pumpWidget(_harness(const Column(
      children: [
        LoadingState(message: 'Loading model'),
        EmptyState(
          icon: Icons.inbox,
          title: 'Nothing saved',
          message: 'No observations yet.',
          actionLabel: 'Add observation',
          onAction: null,
        ),
        ErrorState(message: 'Camera unavailable', onRetry: null),
      ],
    )));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Loading: Loading model')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Nothing saved')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Error: Camera unavailable')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('accessible controls carry values for screen readers', (tester) async {
    await tester.pumpWidget(_harness(Column(
      children: [
        AccessibleSlider(
          label: 'Text size',
          value: 1.0,
          min: 0.8,
          max: 2.0,
          divisions: 12,
          valueLabel: '1.00x',
          onChanged: (_) {},
        ),
        AccessibleToggle(
          title: 'High contrast',
          value: true,
          onChanged: (_) {},
        ),
      ],
    )));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Text size')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('High contrast')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('cards use theme surfaces without hardcoded borders', (tester) async {
    Widget widget;
    await tester.pumpWidget(_harness(const AppCard(child: Text('Card content'))));
    widget = tester.widget(find.byType(Card));
    final card = widget as Card;
    expect(card.color, isNull);
  });
}
