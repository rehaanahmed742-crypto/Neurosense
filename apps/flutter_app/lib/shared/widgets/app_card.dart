import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = AppTokens.spaceXL,
    this.semanticLabel,
    this.accentColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double padding;
  final String? semanticLabel;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: EdgeInsets.all(padding),
      child: child,
    );
    final decorated = accentColor == null
        ? content
        : Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  accentColor!.withValues(alpha: 0.08),
                  Colors.transparent,
                ],
              ),
            ),
            child: content,
          );

    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? decorated
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              child: decorated,
            ),
    );
    if (onTap == null) return card;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: card,
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
  });

  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleLarge),
              if (subtitle != null) ...[
                const SizedBox(height: AppTokens.spaceXS),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (action != null) action!,
      ],
    );
  }
}

class MetricText extends StatelessWidget {
  const MetricText({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.caption,
  });

  final String label;
  final String value;
  final String? unit;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label $value${unit == null ? '' : ' $unit'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppTokens.spaceXS),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: theme.textTheme.headlineMedium),
              if (unit != null) ...[
                const SizedBox(width: AppTokens.spaceXS),
                Text(unit!, style: theme.textTheme.labelMedium),
              ],
            ],
          ),
          if (caption != null) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              caption!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
