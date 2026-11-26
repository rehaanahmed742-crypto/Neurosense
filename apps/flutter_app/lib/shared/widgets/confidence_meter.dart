import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Shows a real confidence value with an accessible progress semantic.
class ConfidenceMeter extends StatelessWidget {
  const ConfidenceMeter({
    super.key,
    required this.value,
    this.label = 'Confidence',
    this.uncertain = false,
  }) : assert(value >= 0 && value <= 1);

  final double value;
  final String label;
  final bool uncertain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = (value * 100).toStringAsFixed(1);
    final colour = uncertain ? theme.colorScheme.error : theme.colorScheme.primary;
    return Semantics(
      label: '$label $percent percent${uncertain ? ', uncertain' : ''}',
      value: '$percent%',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
              Text(
                '$percent%',
                style: theme.textTheme.titleMedium?.copyWith(color: colour),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 8,
              backgroundColor: theme.dividerColor,
              valueColor: AlwaysStoppedAnimation<Color>(colour),
            ),
          ),
          if (uncertain) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Low confidence — the result is shown as uncertain.',
              style: theme.textTheme.bodyMedium?.copyWith(color: colour),
            ),
          ],
        ],
      ),
    );
  }
}
