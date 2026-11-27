import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_strings.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_tokens.dart';
import 'app_sheet.dart';

/// Single source of truth for the nine destinations and their route paths.
abstract final class AppNavigation {
  static const List<({String label, IconData icon, String path})> destinations = [
    (label: AppStrings.dashboard, icon: Icons.grid_view_outlined, path: AppRoutes.dashboard),
    (label: AppStrings.gestureMind, icon: Icons.back_hand_outlined, path: AppRoutes.gestureMind),
    (label: AppStrings.mindPicture, icon: Icons.visibility_outlined, path: AppRoutes.mindPicture),
    (label: AppStrings.sharedContext, icon: Icons.forum_outlined, path: AppRoutes.sharedContext),
    (label: AppStrings.safePath, icon: Icons.explore_outlined, path: AppRoutes.safePath),
    (label: AppStrings.visualMemory, icon: Icons.psychology_outlined, path: AppRoutes.visualMemory),
    (label: AppStrings.bioSense, icon: Icons.graphic_eq_outlined, path: AppRoutes.bioSense),
    (label: AppStrings.researchLab, icon: Icons.science_outlined, path: AppRoutes.researchLab),
    (label: AppStrings.settings, icon: Icons.settings_outlined, path: AppRoutes.settings),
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

  /// Secondary routes select "More" in the bottom bar, never Dashboard.
  /// The centre mic position represents SharedContext.
  static int bottomIndex(String path) {
    if (path == AppRoutes.dashboard) return 0;
    if (path == AppRoutes.gestureMind) return 1;
    if (path == AppRoutes.sharedContext) return 2;
    if (path == AppRoutes.mindPicture) return 3;
    return 4;
  }
}

/// Router-level shell. Screens provide body content only.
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
    if (path == currentPath) return;
    context.go(path);
  }

  void _openMore(BuildContext context) {
    showAppSheet<void>(
      context: context,
      title: 'All destinations',
      children: [
        for (var i = 0; i < AppNavigation.destinations.length; i++)
          Semantics(
            selected: i == selectedIndex,
            button: true,
            child: ListTile(
              leading: Icon(AppNavigation.destinations[i].icon),
              title: Text(AppNavigation.destinations[i].label),
              selected: i == selectedIndex,
              onTap: () {
                Navigator.of(context).pop();
                navigate(context, i);
              },
            ),
          ),
      ],
    );
  }

  Widget _brand() {
    return Semantics(
      label: 'NeuroSense X',
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF22D3EE).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppTokens.radiusControl),
            ),
            child: const Icon(Icons.auto_awesome, size: 20, color: Color(0xFF22D3EE)),
          ),
          const SizedBox(width: AppTokens.spaceM),
          const Text(
            'NeuroSense X',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 1000) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: selectedIndex,
                  onDestinationSelected: (index) => navigate(context, index),
                  labelType: NavigationRailLabelType.all,
                  minWidth: 96,
                  extended: constraints.maxWidth >= 1300,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceL),
                    child: _brand(),
                  ),
                  destinations: [
                    for (final destination in AppNavigation.destinations)
                      NavigationRailDestination(
                        icon: Icon(destination.icon),
                        label: Text(destination.label),
                      ),
                  ],
                ),
                VerticalDivider(width: 1, color: theme.dividerColor),
                Expanded(child: child),
              ],
            ),
          );
        }

        final destinations = [
          for (final path in AppNavigation.primaryMobilePaths)
            AppNavigation.destinations[AppNavigation.selectedIndex(path)],
          (
            label: 'More',
            icon: Icons.more_horiz,
            path: '__more__',
          ),
        ];
        final navDestinations = [
          for (final destination in destinations.take(2))
            NavigationDestination(icon: Icon(destination.icon), label: destination.label),
          const NavigationDestination(icon: SizedBox.shrink(), label: ''),
          for (final destination in destinations.skip(2).take(1))
            NavigationDestination(icon: Icon(destination.icon), label: destination.label),
          const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ];
        return Stack(
          children: [
            Scaffold(
              body: child,
              bottomNavigationBar: NavigationBar(
                selectedIndex: AppNavigation.bottomIndex(currentPath),
                onDestinationSelected: (index) {
                  if (index == 2) {
                    context.go(AppRoutes.sharedContext);
                    return;
                  }
                  if (index == 4) {
                    _openMore(context);
                    return;
                  }
                  final path = index < 2
                      ? AppNavigation.primaryMobilePaths[index]
                      : AppNavigation.primaryMobilePaths[2];
                  navigate(context, AppNavigation.selectedIndex(path));
                },
                destinations: navDestinations,
              ),
            ),
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(
                child: Semantics(
                  button: true,
                  label: 'Open SharedContext voice conversation',
                  child: GestureDetector(
                    onTap: () => context.go(AppRoutes.sharedContext),
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.primary,
                        boxShadow: [
                          BoxShadow(
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.mic,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
