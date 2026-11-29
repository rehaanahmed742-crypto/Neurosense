import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/accessibility/voice_command_router.dart';
import '../../core/constants/app_strings.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_tokens.dart';
import 'app_sheet.dart';

/// Single source of truth for the nine destinations and their route paths.
abstract final class AppNavigation {
  static const List<({String label, String subtitle, IconData icon, String path})> destinations = [
    (
      label: AppStrings.dashboard,
      subtitle: 'Platform overview & system status',
      icon: Icons.grid_view_rounded,
      path: AppRoutes.dashboard,
    ),
    (
      label: AppStrings.gestureMind,
      subtitle: '11 generic static gestures — not ISL',
      icon: Icons.back_hand_outlined,
      path: AppRoutes.gestureMind,
    ),
    (
      label: AppStrings.mindPicture,
      subtitle: 'On-device object detection & speech',
      icon: Icons.visibility_outlined,
      path: AppRoutes.mindPicture,
    ),
    (
      label: AppStrings.sharedContext,
      subtitle: 'Speech & text dialogue bridge',
      icon: Icons.forum_outlined,
      path: AppRoutes.sharedContext,
    ),
    (
      label: AppStrings.safePath,
      subtitle: 'Planned environmental awareness',
      icon: Icons.explore_outlined,
      path: AppRoutes.safePath,
    ),
    (
      label: AppStrings.visualMemory,
      subtitle: 'Local object location notes',
      icon: Icons.psychology_outlined,
      path: AppRoutes.visualMemory,
    ),
    (
      label: AppStrings.bioSense,
      subtitle: 'Experimental animal sound research',
      icon: Icons.graphic_eq_outlined,
      path: AppRoutes.bioSense,
    ),
    (
      label: AppStrings.researchLab,
      subtitle: 'Verified training metrics & reports',
      icon: Icons.science_outlined,
      path: AppRoutes.researchLab,
    ),
    (
      label: AppStrings.farmManager,
      subtitle: 'Offline livestock & people counts',
      icon: Icons.agriculture_outlined,
      path: AppRoutes.farm,
    ),
    (
      label: AppStrings.settings,
      subtitle: 'Theme, speech rate, contrast & shake',
      icon: Icons.settings_outlined,
      path: AppRoutes.settings,
    ),
  ];

  static const primaryMobilePaths = [
    AppRoutes.dashboard,
    AppRoutes.gestureMind,
    AppRoutes.mindPicture,
    AppRoutes.sharedContext,
  ];

  /// Every route resolves to exactly one destination.
  static int selectedIndex(String path) {
    for (var i = 0; i < destinations.length; i++) {
      if (destinations[i].path == path) return i;
    }
    return 0;
  }

  /// Bottom navigation slot for mobile:
  /// 0 Dashboard | 1 GestureMind | 2 SharedContext (center Speak) | 3 MindPicture | 4 More.
  static int bottomIndex(String path) {
    if (path == AppRoutes.dashboard) return 0;
    if (path == AppRoutes.gestureMind) return 1;
    if (path == AppRoutes.sharedContext) return 2;
    if (path == AppRoutes.mindPicture) return 3;
    return 4;
  }
}

/// Router-level shell. Protects status-bar/cutout safe areas, handles Android Back
/// back to Dashboard, and renders responsive NavigationRail or Midnight Bottom Bar.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.child,
    required this.selectedIndex,
    this.currentPath = AppRoutes.dashboard,
  });

  final Widget child;
  final int selectedIndex;
  final String currentPath;

  void navigate(BuildContext context, int index) {
    final path = AppNavigation.destinations[index].path;
    _navigateToPath(context, path);
  }

  void _navigateToPath(BuildContext context, String path) {
    if (path == currentPath) return;
    context.go(path);
  }

  List<({String label, String subtitle, IconData icon, String path})>
      _visibleDestinations(bool simpleCareMode) {
    if (!simpleCareMode) return AppNavigation.destinations;
    return AppNavigation.destinations
        .where((d) => d.path != AppRoutes.researchLab)
        .toList(growable: false);
  }

  void _openMore(BuildContext context, {required bool simpleCareMode}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final destinations = _visibleDestinations(simpleCareMode);
    showAppSheet<void>(
      context: context,
      title: 'All destinations',
      children: [
        for (final destination in destinations)
          _MoreDestinationTile(
            destination: destination,
            selected: destination.path == currentPath,
            accent: AppTokens.moduleAccent(destination.path, dark: isDark),
            oversized: simpleCareMode,
            onTap: () {
              Navigator.of(context).pop();
              _navigateToPath(context, destination.path);
            },
          ),
      ],
    );
  }

  Widget _brand(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final tokens = AppTokens.of(dark: isDark, highContrast: highContrast);
    return Semantics(
      label: AppStrings.appName,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceM),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    tokens.accent.withValues(alpha: 0.25),
                    tokens.accentAlt.withValues(alpha: 0.14),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                border: Border.all(color: tokens.accent.withValues(alpha: 0.4)),
              ),
              child: Icon(Icons.auto_awesome, size: 20, color: tokens.accent),
            ),
            const SizedBox(width: AppTokens.spaceM),
            Text(
              AppStrings.appName,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  VoiceCommandController? _maybeVoiceController(BuildContext context) {
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(voiceCommandProvider);
    } catch (_) {
      return null;
    }
  }

  Widget _buildBodyWithVoiceBanner(
    BuildContext context,
    VoiceCommandController? voiceController,
  ) {
    if (voiceController == null) return child;
    return ListenableBuilder(
      listenable: voiceController,
      builder: (context, _) {
        if (!voiceController.isListening &&
            voiceController.errorMessage == null) {
          return child;
        }
        final theme = Theme.of(context);
        final isListening = voiceController.isListening;
        final text = isListening
            ? (voiceController.transcript.isEmpty
                ? 'Listening: say Vision or SafePath...'
                : 'Listening: "${voiceController.transcript}"')
            : voiceController.errorMessage!;
        return Column(
          children: [
            Material(
              color: isListening
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceM,
                  vertical: AppTokens.spaceS,
                ),
                child: Row(
                  children: [
                    Icon(
                      isListening ? Icons.mic_rounded : Icons.mic_off_outlined,
                      size: 18,
                      color: isListening
                          ? theme.colorScheme.onPrimaryContainer
                          : theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: AppTokens.spaceS),
                    Expanded(
                      child: Text(
                        text,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: isListening
                              ? theme.colorScheme.onPrimaryContainer
                              : theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    if (isListening)
                      TextButton(
                        onPressed: voiceController.stopListening,
                        child: const Text('Stop'),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }

  Widget? _buildVoiceFab(
    BuildContext context,
    VoiceCommandController? voiceController, {
    bool simpleCareMode = false,
  }) {
    if (voiceController == null) {
      return Semantics(
        button: true,
        label: 'Voice command microphone. Say Vision or SafePath.',
        child: simpleCareMode
            ? const FloatingActionButton(
                heroTag: 'voice_command_fab',
                tooltip: 'Voice command',
                onPressed: null,
                child: Icon(Icons.mic_none_rounded, size: 28),
              )
            : const FloatingActionButton.small(
                heroTag: 'voice_command_fab',
                tooltip: 'Voice command',
                onPressed: null,
                child: Icon(Icons.mic_none_rounded),
              ),
      );
    }
    return ListenableBuilder(
      listenable: voiceController,
      builder: (context, _) {
        final listening = voiceController.isListening;
        final theme = Theme.of(context);
        final bg = listening ? theme.colorScheme.error : theme.colorScheme.primary;
        final fg = listening ? theme.colorScheme.onError : theme.colorScheme.onPrimary;
        final icon = Icon(
          listening ? Icons.mic_rounded : Icons.mic_none_rounded,
          size: simpleCareMode ? 28 : 24,
        );
        return Semantics(
          button: true,
          label: 'Voice command microphone. Say Vision or SafePath.',
          child: simpleCareMode
              ? FloatingActionButton(
                  heroTag: 'voice_command_fab',
                  tooltip: listening ? 'Stop voice command' : 'Voice command',
                  backgroundColor: bg,
                  foregroundColor: fg,
                  onPressed: voiceController.listenOnce,
                  child: icon,
                )
              : FloatingActionButton.small(
                  heroTag: 'voice_command_fab',
                  tooltip: listening ? 'Stop voice command' : 'Voice command',
                  backgroundColor: bg,
                  foregroundColor: fg,
                  onPressed: voiceController.listenOnce,
                  child: icon,
                ),
        );
      },
    );
  }

  bool _hasProviderScope(BuildContext context) {
    try {
      ProviderScope.containerOf(context, listen: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasProviderScope(context)) {
      return Consumer(
        builder: (context, ref, _) {
          final simpleCareMode =
              ref.watch(settingsProvider).valueOrNull?.simpleCareMode ?? false;
          return _buildShell(context, simpleCareMode: simpleCareMode);
        },
      );
    }
    return _buildShell(context, simpleCareMode: false);
  }

  Widget _buildShell(BuildContext context, {required bool simpleCareMode}) {
    final theme = Theme.of(context);
    final isRoot = currentPath == AppRoutes.dashboard;
    final voiceController = _maybeVoiceController(context);
    final visibleDestinations = _visibleDestinations(simpleCareMode);
    final railIndex = visibleDestinations.indexWhere((d) => d.path == currentPath);

    return PopScope(
      canPop: isRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !isRoot) {
          context.go(AppRoutes.dashboard);
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 900) {
            return Scaffold(
              floatingActionButton: _buildVoiceFab(
                context,
                voiceController,
                simpleCareMode: simpleCareMode,
              ),
              body: SafeArea(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: railIndex >= 0 ? railIndex : null,
                      onDestinationSelected: (index) => _navigateToPath(
                        context,
                        visibleDestinations[index].path,
                      ),
                      labelType: constraints.maxWidth >= 1240
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      minWidth: simpleCareMode ? 104 : 92,
                      extended: constraints.maxWidth >= 1240,
                      leading: Padding(
                        padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceL),
                        child: constraints.maxWidth >= 1240
                            ? _brand(context)
                            : Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                                  border: Border.all(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Icon(
                                  Icons.auto_awesome,
                                  size: 20,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                      ),
                      destinations: [
                        for (final destination in visibleDestinations)
                          NavigationRailDestination(
                            icon: Icon(
                              destination.icon,
                              size: simpleCareMode ? 28 : 24,
                            ),
                            label: Text(destination.label),
                          ),
                      ],
                    ),
                    VerticalDivider(width: 1, color: theme.dividerColor),
                    Expanded(
                      child: _buildBodyWithVoiceBanner(context, voiceController),
                    ),
                  ],
                ),
              ),
            );
          }

          final activeBottom = AppNavigation.bottomIndex(currentPath);
          return Scaffold(
            floatingActionButton: _buildVoiceFab(
              context,
              voiceController,
              simpleCareMode: simpleCareMode,
            ),
            body: SafeArea(
              bottom: false,
              child: _buildBodyWithVoiceBanner(context, voiceController),
            ),
            bottomNavigationBar: _MidnightBottomBar(
              selectedIndex: activeBottom,
              simpleCareMode: simpleCareMode,
              onTap: (index) {
                if (index == 0) {
                  navigate(context, AppNavigation.selectedIndex(AppRoutes.dashboard));
                } else if (index == 1) {
                  navigate(context, AppNavigation.selectedIndex(AppRoutes.gestureMind));
                } else if (index == 2) {
                  navigate(context, AppNavigation.selectedIndex(AppRoutes.sharedContext));
                } else if (index == 3) {
                  navigate(context, AppNavigation.selectedIndex(AppRoutes.mindPicture));
                } else {
                  _openMore(context, simpleCareMode: simpleCareMode);
                }
              },
            ),
          );
        },
      ),
    );
  }
}

class _MidnightBottomBar extends StatelessWidget {
  const _MidnightBottomBar({
    required this.selectedIndex,
    required this.onTap,
    this.simpleCareMode = false,
  });

  final int selectedIndex;
  final ValueChanged<int> onTap;
  final bool simpleCareMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final tokens = AppTokens.of(dark: isDark, highContrast: highContrast);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(
          top: BorderSide(
            color: tokens.divider,
            width: highContrast ? 1.5 : 1.0,
          ),
        ),
        boxShadow: [
          if (isDark && !highContrast)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: simpleCareMode ? 84 : 74),
          child: Row(
            children: [
              _NavSlot(
                icon: Icons.grid_view_rounded,
                label: 'Dashboard',
                selected: selectedIndex == 0,
                onTap: () => onTap(0),
              ),
              _NavSlot(
                icon: Icons.back_hand_outlined,
                label: 'Gesture',
                semanticLabel: AppStrings.gestureMind,
                selected: selectedIndex == 1,
                onTap: () => onTap(1),
              ),
              _CenterSpeakButton(
                selected: selectedIndex == 2,
                onTap: () => onTap(2),
              ),
              _NavSlot(
                icon: Icons.visibility_outlined,
                label: 'Vision',
                semanticLabel: AppStrings.mindPicture,
                selected: selectedIndex == 3,
                onTap: () => onTap(3),
              ),
              _NavSlot(
                icon: Icons.more_horiz_rounded,
                label: 'More',
                selected: selectedIndex == 4,
                onTap: () => onTap(4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavSlot extends StatelessWidget {
  const _NavSlot({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final String? semanticLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final tokens = AppTokens.of(
      dark: theme.brightness == Brightness.dark,
      highContrast: highContrast,
    );
    final color = selected ? tokens.accent : tokens.muted;

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: semanticLabel ?? label,
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: AppTokens.motionFast,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: selected
                        ? tokens.accent.withValues(alpha: highContrast ? 0.28 : 0.16)
                        : Colors.transparent,
                    border: selected && highContrast
                        ? Border.all(color: tokens.accent, width: 1.5)
                        : null,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                  ),
                  child: Icon(icon, size: 22, color: color),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? tokens.ink : tokens.muted,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CenterSpeakButton extends StatelessWidget {
  const _CenterSpeakButton({
    required this.selected,
    required this.onTap,
  });

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final tokens = AppTokens.of(dark: isDark, highContrast: highContrast);

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: 'Open SharedContext speech and text conversation',
        excludeSemantics: true,
        child: InkResponse(
          onTap: onTap,
          radius: 38,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 48,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [tokens.accent, tokens.accentAlt],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    border: selected
                        ? Border.all(
                            color: isDark ? Colors.white : tokens.ink,
                            width: 2,
                          )
                        : (highContrast
                            ? Border.all(color: tokens.divider, width: 1.5)
                            : null),
                    boxShadow: [
                      if (!highContrast)
                        BoxShadow(
                          color: tokens.accent.withValues(alpha: selected ? 0.45 : 0.24),
                          blurRadius: selected ? 14 : 8,
                        ),
                    ],
                  ),
                  child: Icon(
                    Icons.mic_rounded,
                    size: 21,
                    color: isDark ? tokens.background : Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Speak',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? tokens.accent : tokens.muted,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MoreDestinationTile extends StatelessWidget {
  const _MoreDestinationTile({
    required this.destination,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.oversized = false,
  });

  final ({String label, String subtitle, IconData icon, String path}) destination;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final bool oversized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: oversized ? AppTokens.spaceM : AppTokens.spaceS,
        ),
        child: Material(
          color: selected ? accent.withValues(alpha: 0.12) : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppTokens.radiusControl),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: oversized ? AppTokens.spaceL : AppTokens.spaceM,
                vertical: oversized ? AppTokens.spaceL : AppTokens.spaceM,
              ),
              child: Row(
                children: [
                  Container(
                    width: oversized ? 48 : 40,
                    height: oversized ? 48 : 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      destination.icon,
                      size: oversized ? 24 : 20,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          destination.label,
                          style: oversized
                              ? theme.textTheme.titleMedium
                              : theme.textTheme.titleSmall,
                        ),
                        Text(
                          destination.subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(Icons.check_circle, size: 20, color: accent)
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
