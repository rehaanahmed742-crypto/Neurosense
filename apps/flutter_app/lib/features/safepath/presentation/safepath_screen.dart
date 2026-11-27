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
                'SafePath is not active in this build. It does not perform live '
                'obstacle detection, distance measurement, or collision prevention.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'Implemented in this build'),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  children: [
                    _row(
                      theme,
                      Icons.block_outlined,
                      'None active — SafePath does not perform live obstacle detection, '
                      'distance measurement, or collision prevention.',
                    ),
                    _row(
                      theme,
                      Icons.photo_camera_outlined,
                      'For manual single-frame 2D object capture (without distance), '
                      'use MindPicture.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'Planned (requires a validated depth model)'),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  children: [
                    _row(theme, Icons.visibility_outlined, 'Relative obstacle guidance'),
                    _row(theme, Icons.volume_up_outlined, 'Optional spoken guidance'),
                    _row(theme, Icons.vibration, 'Optional haptic alerts'),
                    _row(theme, Icons.tune, 'User-controlled alert sensitivity'),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceXL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.science_outlined, size: 20, color: theme.colorScheme.primary),
                        const SizedBox(width: AppTokens.spaceS),
                        Expanded(
                          child: Text(
                            'Experimental perception research',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTokens.spaceS),
                    const StatusPill(
                      label: 'Planned / Unavailable — no depth model bundled',
                      tone: StatusTone.neutral,
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    _row(
                      theme,
                      Icons.straighten_outlined,
                      'Relative disparity != metric distance: lightweight monocular depth '
                      'candidates (e.g., MiDaS v2.1 Small TFLite, Depth Anything V2 Small) '
                      'estimate relative inverse depth only, not calibrated meters.',
                    ),
                    _row(
                      theme,
                      Icons.wb_shade_outlined,
                      'Known failure modes: low lighting, glass or reflective surfaces, '
                      'uniform walls, and sudden drop-offs (stairs or curbs) can yield '
                      'unreliable disparity.',
                    ),
                    _row(
                      theme,
                      Icons.download_for_offline_outlined,
                      'Zero large model download is performed without approval. No live '
                      'navigation, collision prevention, or mobility-aid replacement is claimed.',
                    ),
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
                    const Text('• Never a guarantee of a safe path or collision prevention.'),
                    const Text('• Not a navigation system — supplementary environmental research only.'),
                    const Text('• Does not replace a white cane, guide dog or other mobility aid.'),
                    const Text('• No distance measurement is performed without a validated depth model.'),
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
        crossAxisAlignment: CrossAxisAlignment.start,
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
          'A future version would require a validated depth model before offering '
          'relative left, right and front obstacle guidance, with optional spoken '
          'or haptic alerts and user-controlled sensitivity.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceL),
        Text(
          'It will always state uncertainty, avoid excessive false alerts and remain '
          'supplementary to established mobility aids rather than preventing collisions.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}
