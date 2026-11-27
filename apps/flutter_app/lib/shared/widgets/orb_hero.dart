import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// A calm, drawn "assistance orb" used as the product's signature element.
/// It is decorative only; the controls below it are the real actions.
class OrbHero extends StatelessWidget {
  const OrbHero({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: 'Assistance options',
      child: Container(
        padding: const EdgeInsets.all(AppTokens.spaceXL),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.radiusHero),
          gradient: LinearGradient(
            colors: [
              theme.colorScheme.surface,
              theme.colorScheme.primary.withValues(alpha: 0.08),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 150,
              child: Center(
                child: CustomPaint(
                  size: const Size(150, 150),
                  painter: _OrbPainter(accent: theme.colorScheme.primary),
                ),
              ),
            ),
            const SizedBox(height: AppTokens.spaceL),
            Text(
              'What would you like to do?',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Choose an assistive mode. Everything runs on this device.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTokens.spaceL),
            child,
          ],
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  const _OrbPainter({required this.accent});

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.42;
    final sphere = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.35),
          colors: [
            accent.withValues(alpha: 0.55),
            accent.withValues(alpha: 0.16),
            Colors.transparent,
          ],
        ).createShader(sphere),
    );
    for (var i = 0; i < 4; i++) {
      final r = radius * (0.55 + i * 0.14);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        math.pi * (0.15 + i * 0.13),
        math.pi * 1.05,
        false,
        Paint()
          ..color = accent.withValues(alpha: 0.5 - i * 0.09)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
    canvas.drawCircle(
      center + const Offset(-16, -18),
      10,
      Paint()..color = Colors.white.withValues(alpha: 0.35),
    );
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.accent != accent;
}
