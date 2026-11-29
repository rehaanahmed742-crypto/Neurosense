import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/biosense/presentation/biosense_screen.dart';
import '../../features/farm/presentation/farm_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/gesturemind/presentation/gesturemind_screen.dart';
import '../../features/mindpicture/presentation/mindpicture_screen.dart';
import '../../features/research_lab/presentation/research_lab_screen.dart';
import '../../features/safepath/presentation/safepath_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/sharedcontext/presentation/sharedcontext_screen.dart';
import '../../features/visualmemory/presentation/visualmemory_screen.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/state_view.dart';
import '../theme/app_tokens.dart';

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
  static const farm = '/farm';
}

/// Smooth opaque transition anchored on the theme ground so route switches
/// never flash an empty white window.
CustomTransitionPage<void> _shellPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    transitionDuration: AppTokens.motionFast,
    reverseTransitionDuration: AppTokens.motionFast,
    child: Builder(
      builder: (context) => ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: child,
      ),
    ),
    transitionsBuilder: (context, animation, secondaryAnimation, page) {
      if (MediaQuery.disableAnimationsOf(context)) {
        return page;
      }
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
        child: page,
      );
    },
  );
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
            selectedIndex: AppNavigation.selectedIndex(path),
            currentPath: path,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.dashboard,
            pageBuilder: (_, state) => _shellPage(state, const DashboardScreen()),
          ),
          GoRoute(
            path: AppRoutes.gestureMind,
            pageBuilder: (_, state) => _shellPage(state, const GestureMindScreen()),
          ),
          GoRoute(
            path: AppRoutes.mindPicture,
            pageBuilder: (_, state) => _shellPage(state, const MindPictureScreen()),
          ),
          GoRoute(
            path: AppRoutes.sharedContext,
            pageBuilder: (_, state) => _shellPage(state, const SharedContextScreen()),
          ),
          GoRoute(
            path: AppRoutes.safePath,
            pageBuilder: (_, state) => _shellPage(state, const SafePathScreen()),
          ),
          GoRoute(
            path: AppRoutes.visualMemory,
            pageBuilder: (_, state) => _shellPage(state, const VisualMemoryScreen()),
          ),
          GoRoute(
            path: AppRoutes.bioSense,
            pageBuilder: (_, state) => _shellPage(state, const BioSenseScreen()),
          ),
          GoRoute(
            path: AppRoutes.researchLab,
            pageBuilder: (_, state) => _shellPage(state, const ResearchLabScreen()),
          ),
          GoRoute(
            path: AppRoutes.farm,
            pageBuilder: (_, state) => _shellPage(state, const FarmScreen()),
          ),
          GoRoute(
            path: AppRoutes.settings,
            pageBuilder: (_, state) => _shellPage(state, const SettingsScreen()),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppTokens.spaceXL),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ErrorState(
                message: 'The requested destination (${state.uri}) could not be opened.',
              ),
              const SizedBox(height: AppTokens.spaceL),
              PrimaryAction(
                label: 'Back to dashboard',
                icon: Icons.home_outlined,
                onPressed: () => context.go(AppRoutes.dashboard),
              ),
            ],
          ),
        ),
      ),
    ),
  );
});
