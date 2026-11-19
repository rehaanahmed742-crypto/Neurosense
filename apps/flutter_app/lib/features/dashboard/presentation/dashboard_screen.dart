import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../shared/widgets/app_shell.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider);
    return AppShell(
      selectedIndex: 0,
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Good to see you.', style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 6),
                  Text(AppStrings.tagline, style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('System status', style: theme.textTheme.titleLarge),
                          const SizedBox(height: 14),
                          _statusRow(Icons.cloud_off, 'Offline core', 'Available without internet'),
                          const SizedBox(height: 10),
                          _statusRow(Icons.model_training, 'Inference models', 'None loaded — train with real data first'),
                          const SizedBox(height: 10),
                          _statusRow(
                            Icons.privacy_tip_outlined,
                            'Local data',
                            settings.maybeWhen(
                              data: (_) => 'Stored on this device only',
                              orElse: () => 'Loading preferences…',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('Modules', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final crossAxisCount = constraints.maxWidth > 900 ? 3 : (constraints.maxWidth > 560 ? 2 : 1);
                      return GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 14,
                        childAspectRatio: 1.35,
                        children: [
                          for (var i = 1; i < AppShell.destinations.length - 1; i++)
                            _moduleCard(context, i),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  Text(AppStrings.disclaimer, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(value),
            ],
          ),
        ),
      ],
    );
  }

  Widget _moduleCard(BuildContext context, int index) {
    final destination = AppShell.destinations[index];
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => context.go(destination.$3),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(destination.$2, size: 30, color: Theme.of(context).colorScheme.primary),
              Text(destination.$1, style: Theme.of(context).textTheme.titleLarge),
              const Icon(Icons.arrow_forward_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
