import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/biosense/presentation/biosense_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/gesturemind/presentation/gesturemind_screen.dart';
import '../../features/mindpicture/presentation/mindpicture_screen.dart';
import '../../features/research_lab/presentation/research_lab_screen.dart';
import '../../features/safepath/presentation/safepath_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/sharedcontext/presentation/sharedcontext_screen.dart';
import '../../features/visualmemory/presentation/visualmemory_screen.dart';

import '../../shared/widgets/app_shell.dart';

abstract final class AppRoutes {
  static const dashboard = '/';
  static const gestureMind = '/gesturemind';
  static const mindPicture = '/mindpicture';
  static const sharedContext = '/sharedcontext';
  static const safePath = '/safepath';
  static const visualMemory = '/visualmemory';
  static const bioSense = '/biosense';
  static const researchLab = '/research-lab';
  static const settings = '/settings';
}

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: AppRoutes.dashboard,
    debugLogDiagnostics: false,
    routes: [
      ShellRoute(
        builder: (context, state, child) {
          final path = state.uri.path;
          return AppShell(
            child: child,
            selectedIndex: AppNavigation.selectedIndex(path),
            currentPath: path,
          );
        },
        routes: [
          GoRoute(path: AppRoutes.dashboard, builder: (_, __) => const DashboardScreen()),
          GoRoute(path: AppRoutes.gestureMind, builder: (_, __) => const GestureMindScreen()),
          GoRoute(path: AppRoutes.mindPicture, builder: (_, __) => const MindPictureScreen()),
          GoRoute(path: AppRoutes.sharedContext, builder: (_, __) => const SharedContextScreen()),
          GoRoute(path: AppRoutes.safePath, builder: (_, __) => const SafePathScreen()),
          GoRoute(path: AppRoutes.visualMemory, builder: (_, __) => const VisualMemoryScreen()),
          GoRoute(path: AppRoutes.bioSense, builder: (_, __) => const BioSenseScreen()),
          GoRoute(path: AppRoutes.researchLab, builder: (_, __) => const ResearchLabScreen()),
          GoRoute(path: AppRoutes.settings, builder: (_, __) => const SettingsScreen()),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('Page not found')),
      body: Center(
        child: FilledButton(
          onPressed: () => context.go(AppRoutes.dashboard),
          child: const Text('Back to dashboard'),
        ),
      ),
    ),
  );
});
