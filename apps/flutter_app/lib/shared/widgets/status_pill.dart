import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

enum StatusTone { neutral, info, success, warning, error }

/// Status is never colour-only: an icon and a text label are always present.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
  });

  final String label;
  final StatusTone tone;
  final IconData? icon;

  (Color, IconData) _resolve(BuildContext context) {
    final tokens = AppTokens.of(
      dark: Theme.of(context).brightness == Brightness.dark,
    );
    return switch (tone) {
      StatusTone.info => (tokens.info, Icons.info_outline),
      StatusTone.success => (tokens.positive, Icons.check_circle_outline),
      StatusTone.warning => (tokens.warning, Icons.warning_amber_outlined),
      StatusTone.error => (tokens.negative, Icons.error_outline),
      StatusTone.neutral => (tokens.muted, Icons.circle_outlined),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (colour, fallbackIcon) = _resolve(context);
    final textStyle = Theme.of(context).textTheme.labelMedium;
    return Semantics(
      label: 'Status: $label',
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceM,
          vertical: AppTokens.spaceS,
        ),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon ?? fallbackIcon, size: 14, color: colour),
            const SizedBox(width: AppTokens.spaceS),
            Text(label, style: textStyle?.copyWith(color: colour)),
          ],
        ),
      ),
    );
  }
}
