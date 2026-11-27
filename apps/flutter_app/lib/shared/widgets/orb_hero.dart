import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Atmospheric midnight AI hero card with a concentric orbital neural emblem.
/// Purely decorative visual anchor above real controls passed via [child] and [footer].
class OrbHero extends StatelessWidget {
  const OrbHero({
    super.key,
    required this.child,
    this.badge,
    this.footer,
  });

  final Widget child;
  final Widget? badge;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tokens = AppTokens.of(dark: isDark);
    return Semantics(
      container: true,
      label: 'Assistance options',
      child: Container(
        padding: const EdgeInsets.all(AppTokens.spaceXL),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.radiusHero),
          border: Border.all(
            color: tokens.accent.withValues(alpha: isDark ? 0.30 : 0.22),
          ),
          gradient: LinearGradient(
            colors: isDark
                ? [
                    tokens.surface,
                    const Color(0xFF0E1D34),
                    tokens.accent.withValues(alpha: 0.16),
                  ]
                : [
                    tokens.surface,
                    tokens.raised,
                    tokens.accent.withValues(alpha: 0.10),
                  ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            if (isDark)
              BoxShadow(
                color: tokens.accent.withValues(alpha: 0.09),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (badge != null) ...[
              Align(alignment: Alignment.center, child: badge!),
              const SizedBox(height: AppTokens.spaceM),
            ],
            SizedBox(
              height: 112,
              child: Center(
                child: CustomPaint(
                  size: const Size(124, 112),
                  painter: _OrbPainter(
                    accent: tokens.accent,
                    accentAlt: tokens.accentAlt,
                    isDark: isDark,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppTokens.spaceM),
            Text(
              'On-Device Assistive Intelligence',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              'Private vision, speech, and gesture tools running offline on this device.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTokens.spaceL),
            child,
            if (footer != null) ...[
              const SizedBox(height: AppTokens.spaceM),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  const _OrbPainter({
    required this.accent,
    required this.accentAlt,
    required this.isDark,
  });

  final Color accent;
  final Color accentAlt;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * 0.44;
    final sphere = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius * 1.15,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: isDark ? 0.26 : 0.16),
            accentAlt.withValues(alpha: isDark ? 0.08 : 0.04),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 1.15)),
    );

    canvas.drawCircle(
      center,
      radius * 0.62,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.32, -0.35),
          colors: [
            Colors.white.withValues(alpha: isDark ? 0.48 : 0.7),
            accent.withValues(alpha: 0.74),
            accentAlt.withValues(alpha: 0.28),
            Colors.transparent,
          ],
        ).createShader(sphere),
    );

    for (var i = 0; i < 4; i++) {
      final r = radius * (0.58 + i * 0.15);
      final start = math.pi * (0.12 + i * 0.22);
      final sweep = math.pi * (1.18 - i * 0.12);
      final ringColor = (i.isEven ? accent : accentAlt).withValues(alpha: 0.68 - i * 0.11);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        start,
        sweep,
        false,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = i == 0 ? 2.0 : 1.5,
      );

      final nodeAngle = start + sweep;
      final nodePos = Offset(
        center.dx + r * math.cos(nodeAngle),
        center.dy + r * math.sin(nodeAngle),
      );
      canvas.drawCircle(nodePos, 3.0, Paint()..color = ringColor.withValues(alpha: 0.95));
    }
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.accent != accent || old.accentAlt != accentAlt || old.isDark != isDark;
}
