import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import 'app_button.dart';

class LoadingState extends StatelessWidget {
  const LoadingState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading: $message',
      liveRegion: true,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: AppTokens.spaceL),
            Text(message, style: Theme.of(context).textTheme.bodyLarge),
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$title. $message',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: theme.colorScheme.primary),
              const SizedBox(height: AppTokens.spaceL),
              Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: AppTokens.spaceS),
              Text(message, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              if (actionLabel != null) ...[
                const SizedBox(height: AppTokens.spaceL),
                PrimaryAction(label: actionLabel!, onPressed: onAction),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.message,
    this.retryLabel = 'Try again',
    this.onRetry,
  });

  final String message;
  final String retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: 'Error: $message',
      liveRegion: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 44, color: theme.colorScheme.error),
              const SizedBox(height: AppTokens.spaceL),
              Text('Something went wrong', style: theme.textTheme.titleLarge),
              const SizedBox(height: AppTokens.spaceS),
              Text(message, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              if (onRetry != null) ...[
                const SizedBox(height: AppTokens.spaceL),
                SecondaryAction(label: retryLabel, icon: Icons.refresh, onPressed: onRetry),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class PermissionState extends StatelessWidget {
  const PermissionState({
    super.key,
    required this.title,
    required this.message,
    required this.onRequest,
    this.onOpenSettings,
  });

  final String title;
  final String message;
  final VoidCallback onRequest;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title $message',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 44),
              const SizedBox(height: AppTokens.spaceL),
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppTokens.spaceS),
              Text(message, style: Theme.of(context).textTheme.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: AppTokens.spaceL),
              PrimaryAction(label: 'Grant permission', icon: Icons.check, onPressed: onRequest),
              if (onOpenSettings != null) ...[
                const SizedBox(height: AppTokens.spaceS),
                TextButton(
                  onPressed: onOpenSettings,
                  child: const Text('Open system settings'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
