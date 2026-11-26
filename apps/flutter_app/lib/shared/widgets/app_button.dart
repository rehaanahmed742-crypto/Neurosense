import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Primary action — one per screen, named for what it does.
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
    final child = FilledButton.icon(
      onPressed: onPressed,
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 20),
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
    final child = OutlinedButton.icon(
      onPressed: onPressed,
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 20),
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

/// Icon-only control with a mandatory accessible label and 48px target.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: SizedBox(
        width: AppTokens.minTouchTarget,
        height: AppTokens.minTouchTarget,
        child: IconButton(
          onPressed: onPressed,
          tooltip: label,
          color: color ?? Theme.of(context).colorScheme.onSurface,
          icon: Icon(icon, size: 22),
        ),
      ),
    );
  }
}
