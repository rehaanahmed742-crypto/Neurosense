import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/status_pill.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final models = ref.watch(modelStatusProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(theme, context),
              const SizedBox(height: AppTokens.spaceXL),
              _assistanceHero(theme, context),
              const SizedBox(height: AppTokens.spaceXL),
              _modelStatus(theme, models),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(
                title: 'Quick actions',
                subtitle: 'The three most used paths, one tap away.',
              ),
              const SizedBox(height: AppTokens.spaceL),
              _quickActions(theme, context),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'Recent activity'),
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Row(
                  children: [
                    Icon(Icons.history, color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
                    const SizedBox(width: AppTokens.spaceM),
                    Expanded(
                      child: Text(
                        'Nothing saved yet. Observations and conversations will appear here.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'More from NeuroSense X'),
              const SizedBox(height: AppTokens.spaceL),
              _secondaryList(theme, context),
              const SizedBox(height: AppTokens.spaceXL),
              Text(
                'Information only — not a medical device or a replacement for mobility aids.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(ThemeData theme, BuildContext context) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NeuroSense X',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              Text('$greeting.', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppTokens.spaceXS),
              Text(AppStrings.tagline, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
        IconAction(
          icon: Icons.settings_outlined,
          label: 'Open settings',
          onPressed: () => context.go(AppRoutes.settings),
        ),
      ],
    );
  }

  Widget _assistanceHero(ThemeData theme, BuildContext context) {
    return Semantics(
      container: true,
      label: 'Start assistance',
      child: Container(
        padding: const EdgeInsets.all(AppTokens.spaceXL),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.radiusHero),
          gradient: LinearGradient(
            colors: [
              theme.colorScheme.surface,
              theme.colorScheme.surface.withValues(alpha: 0.65),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, color: theme.colorScheme.primary),
                const SizedBox(width: AppTokens.spaceS),
                Text('Assistance', style: theme.textTheme.titleLarge),
                const SizedBox(width: AppTokens.spaceS),
                const StatusPill(label: 'Offline ready', tone: StatusTone.success),
              ],
            ),
            const SizedBox(height: AppTokens.spaceL),
            Text(
              'Choose how you want to communicate or understand your surroundings right now.',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: AppTokens.spaceL),
            PrimaryAction(
              label: 'Start Assistance',
              icon: Icons.bolt,
              onPressed: () => _showAssistanceSheet(context),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAssistanceSheet(BuildContext context) async {
    await showAppSheet<void>(
      context: context,
      title: 'Start Assistance',
      children: [
        for (final path in [
          AppRoutes.gestureMind,
          AppRoutes.sharedContext,
          AppRoutes.mindPicture,
        ])
          ListTile(
            leading: Icon(AppNavigation.destinations[AppNavigation.selectedIndex(path)].icon),
            title: Text(AppNavigation.destinations[AppNavigation.selectedIndex(path)].label),
            subtitle: Text(
              path == AppRoutes.gestureMind
                  ? '11 generic gestures — not ISL translation'
                  : path == AppRoutes.sharedContext
                      ? 'Speech and text conversation'
                      : 'Image analysis — no model bundled yet',
            ),
            onTap: () {
              Navigator.of(context).pop();
              context.go(path);
            },
          ),
      ],
    );
  }

  Widget _modelStatus(ThemeData theme, AsyncValue<List<ModelInfo>> models) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(
            title: 'Model status',
            subtitle: 'Loaded from bundled manifests, not hardcoded.',
          ),
          const SizedBox(height: AppTokens.spaceL),
          models.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Text('Could not read model manifests: $error'),
            data: (items) {
              if (items.isEmpty) {
                return const Text('No model manifests are bundled in this build.');
              }
              return Column(
                children: [
                  for (final model in items) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(model.name, style: theme.textTheme.titleMedium),
                              Text(
                                '${model.labels} classes · ${model.version}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        Text(
                          model.accuracy == null
                              ? 'No metric'
                              : '${(model.accuracy! * 100).toStringAsFixed(2)}%',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    if (model.macroF1 != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppTokens.spaceS),
                        child: ConfidenceMeter(
                          value: model.macroF1!,
                          label: 'Macro-F1 (held-out test)',
                        ),
                      ),
                    const SizedBox(height: AppTokens.spaceL),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _quickActions(ThemeData theme, BuildContext context) {
    final paths = [
      AppRoutes.gestureMind,
      AppRoutes.sharedContext,
      AppRoutes.mindPicture,
    ];
    final subtitles = [
      '11 generic gestures · not ISL',
      'Speech and text conversation',
      'No vision model bundled yet',
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900 ? 3 : 1;
        return GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: columns,
          mainAxisSpacing: AppTokens.spaceL,
          crossAxisSpacing: AppTokens.spaceL,
          childAspectRatio: 2.4,
          children: [
            for (var i = 0; i < paths.length; i++)
              AppCard(
                onTap: () => context.go(paths[i]),
                semanticLabel: AppNavigation.destinations[
                    AppNavigation.selectedIndex(paths[i])].label,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Icon(
                      AppNavigation.destinations[AppNavigation.selectedIndex(paths[i])].icon,
                      color: theme.colorScheme.primary,
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppNavigation.destinations[AppNavigation.selectedIndex(paths[i])].label,
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(subtitles[i], style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _secondaryList(ThemeData theme, BuildContext context) {
    final paths = [
      AppRoutes.safePath,
      AppRoutes.visualMemory,
      AppRoutes.bioSense,
      AppRoutes.researchLab,
    ];
    return AppCard(
      padding: AppTokens.spaceS,
      child: Column(
        children: [
          for (final path in paths)
            ListTile(
              leading: Icon(
                AppNavigation.destinations[AppNavigation.selectedIndex(path)].icon,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
              ),
              title: Text(
                AppNavigation.destinations[AppNavigation.selectedIndex(path)].label,
              ),
              subtitle: path == AppRoutes.safePath
                  ? const Text('Under development')
                  : null,
              trailing: path == AppRoutes.safePath
                  ? const StatusPill(label: 'Planned', tone: StatusTone.warning)
                  : const Icon(Icons.chevron_right),
              onTap: () => context.go(path),
            ),
        ],
      ),
    );
  }
}
