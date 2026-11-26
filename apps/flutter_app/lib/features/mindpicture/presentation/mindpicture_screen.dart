import 'package:flutter/material.dart';

import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/status_pill.dart';

class MindPictureScreen extends StatelessWidget {
  const MindPictureScreen({super.key});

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
                  Icon(Icons.visibility_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(
                    child: Text('MindPicture', style: theme.textTheme.headlineMedium),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Not implemented', tone: StatusTone.warning),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Visual assistance is planned. No object detector, OCR model or scene '
                'description model is bundled, so this screen shows no analysis results.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'Capability status'),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  children: [
                    _capability(
                      theme,
                      icon: Icons.check_circle_outline,
                      title: 'Implemented',
                      body: 'None yet. No image is analysed on this device.',
                      colour: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    const Divider(),
                    _capability(
                      theme,
                      icon: Icons.science_outlined,
                      title: 'Experimental',
                      body: 'None yet. No unvalidated model is exposed as a feature.',
                      colour: theme.colorScheme.primary,
                    ),
                    const Divider(),
                    _capability(
                      theme,
                      icon: Icons.schedule,
                      title: 'Planned',
                      body: 'Capture, object recognition, text reading, scene description '
                          'and read-aloud — each requires a properly licensed, tested model.',
                      colour: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              PrimaryAction(
                label: 'Why is capture unavailable?',
                icon: Icons.info_outline,
                expand: true,
                onPressed: () => _showExplanation(context),
              ),
              const SizedBox(height: AppTokens.spaceXL),
              AppCard(
                child: Text(
                  'NeuroSense X never invents objects, text or distances. Until a model '
                  'is bundled and validated, this module stays inactive.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _capability(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String body,
    required Color colour,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceS),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colour),
          const SizedBox(width: AppTokens.spaceM),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: AppTokens.spaceXS),
                Text(body, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showExplanation(BuildContext context) {
    return showAppSheet<void>(
      context: context,
      title: 'Why MindPicture is inactive',
      children: [
        Text(
          'A useful visual assistant needs an on-device model that is licensed for '
          'this use, tested for accuracy and able to run offline. None is bundled yet.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceL),
        Text(
          'Adding an untested model would produce incorrect descriptions for a blind '
          'or low-vision user. That risk is why the capture control is not active.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}
