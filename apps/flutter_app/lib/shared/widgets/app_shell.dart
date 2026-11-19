import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_strings.dart';
import '../../core/routing/app_router.dart';

/// Responsive navigation: rail on desktop, bottom bar on mobile.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.selectedIndex, required this.child});

  final int selectedIndex;
  final Widget child;

  static const List<(String label, IconData icon, String path)> destinations = [
    (AppStrings.dashboard, Icons.dashboard_outlined, AppRoutes.dashboard),
    (AppStrings.gestureMind, Icons.back_hand_outlined, AppRoutes.gestureMind),
    (AppStrings.mindPicture, Icons.visibility_outlined, AppRoutes.mindPicture),
    (AppStrings.sharedContext, Icons.forum_outlined, AppRoutes.sharedContext),
    (AppStrings.safePath, Icons.explore_outlined, AppRoutes.safePath),
    (AppStrings.visualMemory, Icons.psychology_outlined, AppRoutes.visualMemory),
    (AppStrings.bioSense, Icons.graphic_eq_outlined, AppRoutes.bioSense),
    (AppStrings.researchLab, Icons.science_outlined, AppRoutes.researchLab),
    (AppStrings.settings, Icons.settings_outlined, AppRoutes.settings),
  ];

  void navigate(BuildContext context, int index) {
    if (index == selectedIndex) return;
    context.go(destinations[index].$3);
  }

  @override
  Widget build(BuildContext context) {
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
                  leading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Icon(Icons.auto_awesome, size: 32),
                  ),
                  destinations: destinations
                      .map((d) => NavigationRailDestination(
                            icon: Icon(d.$2),
                            label: Text(d.$1),
                          ))
                      .toList(),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: child),
              ],
            ),
          );
        }
        // Mobile keeps four primary destinations in the bottom bar and puts
        // the full nine-item list in a drawer, so nothing is clipped.
        const mobileIndices = [0, 1, 2, 3, 8];
        return Scaffold(
          body: child,
          drawer: Drawer(
            child: SafeArea(
              child: ListView(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('NeuroSense X', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  ),
                  for (var i = 0; i < destinations.length; i++)
                    ListTile(
                      leading: Icon(destinations[i].$2),
                      title: Text(destinations[i].$1),
                      selected: i == selectedIndex,
                      onTap: () {
                        Navigator.of(context).pop();
                        navigate(context, i);
                      },
                    ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: mobileIndices.indexOf(selectedIndex) == -1
                ? 0
                : mobileIndices.indexOf(selectedIndex),
            onDestinationSelected: (index) => navigate(context, mobileIndices[index]),
            destinations: mobileIndices
                .map((i) => NavigationDestination(icon: Icon(destinations[i].$2), label: destinations[i].$1))
                .toList(),
          ),
        );
      },
    );
  }
}
