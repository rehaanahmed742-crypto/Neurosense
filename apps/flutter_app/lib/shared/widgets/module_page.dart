import 'package:flutter/material.dart';

import '../../core/constants/app_strings.dart';

/// Shared header and honest status area for every module screen.
class ModulePage extends StatelessWidget {
  const ModulePage({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    required this.body,
    this.status = AppStrings.noModel,
    this.offlineReady = true,
  });

  final String title;
  final String description;
  final IconData icon;
  final Widget body;
  final String status;
  final bool offlineReady;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(icon, size: 30, color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(title, style: theme.textTheme.headlineMedium),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(description, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, color: theme.colorScheme.secondary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(status, style: theme.textTheme.titleLarge),
                            const SizedBox(height: 6),
                            Text(
                              offlineReady
                                  ? '${AppStrings.noModelBody} ${AppStrings.offlineReady} once a model is provided.'
                                  : AppStrings.noModelBody,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              body,
              const SizedBox(height: 28),
              Text(AppStrings.disclaimer, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
