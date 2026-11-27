import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Shows a real confidence value with an accessible progress semantic.
class ConfidenceMeter extends StatelessWidget {
  const ConfidenceMeter({
    super.key,
    required this.value,
    this.label = 'Confidence',
    this.uncertain = false,
    this.uncertainMessage = 'Low confidence — the result is shown as uncertain.',
  }) : assert(value >= 0 && value <= 1);

  final double value;
  final String label;
  final bool uncertain;
  final String uncertainMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = (value * 100).toStringAsFixed(1);
    final colour = uncertain ? theme.colorScheme.error : theme.colorScheme.primary;
    final secondary = uncertain ? theme.colorScheme.error : theme.colorScheme.secondary;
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
                    color: theme.colorScheme.onSurfaceVariant,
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
          Container(
            height: 9,
            decoration: BoxDecoration(
              color: theme.dividerColor,
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: value.clamp(0.0, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    gradient: LinearGradient(colors: [colour, secondary]),
                  ),
                ),
              ),
            ),
          ),
          if (uncertain) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              uncertainMessage,
              style: theme.textTheme.bodyMedium?.copyWith(color: colour),
            ),
          ],
        ],
      ),
    );
  }
}
