import 'package:flutter/material.dart';

import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/status_pill.dart';

class SafePathScreen extends StatelessWidget {
  const SafePathScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.explore_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(
                    child: Text('SafePath', style: theme.textTheme.headlineMedium),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Under development', tone: StatusTone.warning),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Supplementary environmental awareness is planned. No live obstacle '
                'detection or alerting is active in this build.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'What is planned'),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  children: [
                    _row(theme, Icons.visibility_outlined, 'Camera-based obstacle awareness'),
                    _row(theme, Icons.volume_up_outlined, 'Optional spoken guidance'),
                    _row(theme, Icons.vibration, 'Optional haptic alerts'),
                    _row(theme, Icons.tune, 'User-controlled alert sensitivity'),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              PrimaryAction(
                label: 'How it will work',
                icon: Icons.info_outline,
                expand: true,
                onPressed: () => _showPlan(context),
              ),
              const SizedBox(height: AppTokens.spaceXL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Important limits', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppTokens.spaceS),
                    const Text('• Never a guarantee of a safe path.'),
                    const Text('• Does not replace a white cane, guide dog or other mobility aid.'),
                    const Text('• No unsupported distance measurements will be reported.'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(ThemeData theme, IconData icon, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceS),
      child: Row(
        children: [
          Icon(icon, color: theme.colorScheme.onSurface.withValues(alpha: 0.7)),
          const SizedBox(width: AppTokens.spaceM),
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }

  Future<void> _showPlan(BuildContext context) {
    return showAppSheet<void>(
      context: context,
      title: 'Planned SafePath behaviour',
      children: [
        Text(
          'A future version would use camera observations to describe relative left, '
          'right and front awareness, with optional audio and haptic alerts. Sensitivity '
          'would be user-controlled.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceL),
        Text(
          'It will always state uncertainty, avoid excessive false alerts and remain '
          'supplementary to established mobility aids.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}
