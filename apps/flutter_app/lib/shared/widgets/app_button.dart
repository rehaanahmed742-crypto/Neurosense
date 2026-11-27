import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Primary action — one primary CTA per card/panel, sized cleanly for Row/Wrap/Column.
class PrimaryAction extends StatelessWidget {
  const PrimaryAction({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final child = icon == null
        ? FilledButton(
            onPressed: onPressed,
            child: Text(label),
          )
        : FilledButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 20),
            label: Text(label),
          );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: expand ? SizedBox(width: double.infinity, child: child) : child,
    );
  }
}

class SecondaryAction extends StatelessWidget {
  const SecondaryAction({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final child = icon == null
        ? OutlinedButton(
            onPressed: onPressed,
            child: Text(label),
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 20),
            label: Text(label),
          );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: expand ? SizedBox(width: double.infinity, child: child) : child,
    );
  }
}

/// Icon-only control with a mandatory accessible label and >=48px touch target.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.color,
    this.backgroundColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: SizedBox(
        width: AppTokens.minTouchTarget,
        height: AppTokens.minTouchTarget,
        child: Material(
          color: backgroundColor ?? Colors.transparent,
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          child: IconButton(
            onPressed: onPressed,
            tooltip: label,
            color: color ?? theme.colorScheme.onSurface,
            icon: Icon(icon, size: 22),
          ),
        ),
      ),
    );
  }
}
