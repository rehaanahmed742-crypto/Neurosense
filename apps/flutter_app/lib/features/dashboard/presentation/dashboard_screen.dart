import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/events/app_event.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/sensors/background_shake_service.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/orb_hero.dart';
import '../../../../shared/widgets/status_pill.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(systemStatusProvider);
        ref.invalidate(recentActivityProvider);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AccessibilitySettings();
    final models = ref.watch(modelStatusProvider);
    final system = ref.watch(systemStatusProvider);
    final activity = ref.watch(recentActivityProvider);
    final appEvents = ref.watch(appEventLogProvider);

    if (settings.simpleCareMode) {
      return _simpleCareHome(context, theme, isDark, settings, system);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(theme, isDark, system),
              const SizedBox(height: AppTokens.spaceL),
              _hero(theme, isDark, models),
              const SizedBox(height: AppTokens.spaceM),
              _blindAssistShortcutCard(theme, isDark),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(
                title: 'System & model readiness',
                subtitle: 'Live permissions, offline status, and bundled on-device models.',
              ),
              const SizedBox(height: AppTokens.spaceM),
              _systemAndModels(theme, isDark, system, models),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(
                title: 'All assistive & research modules',
                subtitle: 'Seven focused modules with honest capabilities and local control.',
              ),
              const SizedBox(height: AppTokens.spaceM),
              _allModulesGrid(theme, isDark, models),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(
                title: 'Recent activity',
                subtitle: 'Saved local observations, shared conversation entries, and module events.',
              ),
              const SizedBox(height: AppTokens.spaceM),
              _recentActivity(theme, isDark, activity, appEvents),
              const SizedBox(height: AppTokens.spaceXL),
              Text(
                AppStrings.disclaimer,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(
    ThemeData theme,
    bool isDark,
    AsyncValue<SystemStatusSnapshot> system,
  ) {
    final tokens = AppTokens.of(dark: isDark);
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
    final statusBadge = system.when(
      data: (snap) => StatusPill(
        label: snap.offlineReady
            ? 'Offline · ${snap.bundledModelCount} models'
            : 'No models loaded',
        tone: snap.offlineReady ? StatusTone.success : StatusTone.warning,
        icon: snap.offlineReady ? Icons.offline_pin_outlined : Icons.warning_amber_outlined,
      ),
      loading: () => const StatusPill(label: 'Checking models…', tone: StatusTone.info),
      error: (_, __) => const StatusPill(label: 'Status unavailable', tone: StatusTone.warning),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    tokens.accent.withValues(alpha: 0.25),
                    tokens.accentAlt.withValues(alpha: 0.14),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: tokens.accent.withValues(alpha: 0.35)),
              ),
              child: Icon(Icons.auto_awesome, size: 20, color: tokens.accent),
            ),
            const SizedBox(width: AppTokens.spaceM),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.appName,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: tokens.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text('$greeting.', style: theme.textTheme.headlineMedium),
                ],
              ),
            ),
            IconAction(
              icon: Icons.settings_outlined,
              label: 'Open settings',
              backgroundColor: tokens.surface,
              onPressed: () => context.go(AppRoutes.settings),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceS),
        Wrap(
          spacing: AppTokens.spaceS,
          runSpacing: AppTokens.spaceS,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            statusBadge,
            Text(
              AppStrings.tagline,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _hero(
    ThemeData theme,
    bool isDark,
    AsyncValue<List<ModelInfo>> models,
  ) {
    final modelCount = models.value?.length ?? 0;
    return OrbHero(
      badge: StatusPill(
        label: modelCount > 0
            ? 'Private AI Core · $modelCount Offline Models'
            : 'Private AI Core · Local Execution',
        tone: StatusTone.info,
        icon: Icons.shield_outlined,
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _HeroQuickChip(
                  icon: Icons.back_hand_outlined,
                  label: 'Gesture',
                  semanticLabel: 'Open GestureMind',
                  color: AppTokens.moduleAccent(AppRoutes.gestureMind, dark: isDark),
                  onTap: () => context.go(AppRoutes.gestureMind),
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              Expanded(
                child: _HeroQuickChip(
                  icon: Icons.visibility_outlined,
                  label: 'Vision',
                  semanticLabel: 'Open MindPicture',
                  color: AppTokens.moduleAccent(AppRoutes.mindPicture, dark: isDark),
                  onTap: () => context.go(AppRoutes.mindPicture),
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              Expanded(
                child: _HeroQuickChip(
                  icon: Icons.forum_outlined,
                  label: 'Speak',
                  semanticLabel: 'Open SharedContext',
                  color: AppTokens.moduleAccent(AppRoutes.sharedContext, dark: isDark),
                  onTap: () => context.go(AppRoutes.sharedContext),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Row(
            children: [
              Expanded(
                child: _HeroQuickChip(
                  icon: Icons.menu_book_outlined,
                  label: 'ISL & Reference',
                  semanticLabel: 'Open ISL & Reference in GestureMind',
                  color: AppTokens.moduleAccent(AppRoutes.gestureMind, dark: isDark),
                  onTap: () {
                    ref.read(pendingGestureMindSectionProvider.notifier).state = 'reference';
                    context.go(AppRoutes.gestureMind);
                  },
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              Expanded(
                child: _HeroQuickChip(
                  icon: Icons.mic_rounded,
                  label: 'Voice Command (Mic)',
                  semanticLabel: 'Activate voice command microphone',
                  color: AppTokens.moduleAccent(AppRoutes.safePath, dark: isDark),
                  onTap: () => ref.read(voiceCommandProvider).listenOnce(),
                ),
              ),
            ],
          ),
        ],
      ),
      child: PrimaryAction(
        label: 'Start Assistance',
        icon: Icons.bolt_rounded,
        expand: true,
        onPressed: () => _showAssistanceSheet(context, isDark, models.value ?? const []),
      ),
    );
  }

  Future<void> _enableBackgroundShakeAndVoice() async {
    try {
      final notif = await Permission.notification.request();
      if (!notif.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Notification permission is required for background shake.'),
            ),
          );
        }
        return;
      }
      final started = await BackgroundShakeService().start();
      if (!started) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not start background shake service on this device.'),
            ),
          );
        }
        return;
      }
      final current =
          ref.read(settingsProvider).valueOrNull ?? const AccessibilitySettings();
      await ref.read(settingsProvider.notifier).apply(
            current.copyWith(
              backgroundShakeEnabled: true,
              shakeTarget: ShakeTarget.safePathAndVoice,
            ),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Background shake & voice enabled for SafePath.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not enable background shake: $error')),
        );
      }
    }
  }

  Widget _blindAssistShortcutCard(ThemeData theme, bool isDark) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AccessibilitySettings();
    final safePathAccent = AppTokens.moduleAccent(AppRoutes.safePath, dark: isDark);
    return AppCard(
      padding: AppTokens.spaceM,
      accentColor: safePathAccent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.explore_outlined, size: 20, color: safePathAccent),
              const SizedBox(width: AppTokens.spaceS),
              Expanded(
                child: Text(
                  'Blind Assist · Shake & Voice',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              StatusPill(
                label: settings.backgroundShakeEnabled ? 'Shake active' : 'Tap to enable',
                tone: settings.backgroundShakeEnabled
                    ? StatusTone.success
                    : StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: 'Open SafePath',
                icon: Icons.sensors,
                onPressed: () => context.go(AppRoutes.safePath),
              ),
              if (!settings.backgroundShakeEnabled)
                SecondaryAction(
                  label: 'Enable background shake & voice',
                  icon: Icons.vibration,
                  onPressed: _enableBackgroundShakeAndVoice,
                ),
              SecondaryAction(
                label: 'Caregiver SOS',
                icon: Icons.sos_rounded,
                onPressed: () =>
                    triggerCaregiverSos(ref, rate: settings.speechRate),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _simpleCareHome(
    BuildContext context,
    ThemeData theme,
    bool isDark,
    AccessibilitySettings settings,
    AsyncValue<SystemStatusSnapshot> system,
  ) {
    final tokens = AppTokens.of(dark: isDark, highContrast: true);
    final buttons = [
      (
        label: 'Voice Mic',
        subtitle: 'Speak a destination hands-free',
        icon: Icons.mic_rounded,
        color: tokens.accent,
        onTap: () => ref.read(voiceCommandProvider).listenOnce(),
      ),
      (
        label: 'SafePath',
        subtitle: 'Obstacle & depth awareness',
        icon: Icons.explore_rounded,
        color: AppTokens.moduleAccent(AppRoutes.safePath, dark: isDark),
        onTap: () => context.go(AppRoutes.safePath),
      ),
      (
        label: 'Vision',
        subtitle: 'Describe objects around you',
        icon: Icons.visibility_rounded,
        color: AppTokens.moduleAccent(AppRoutes.mindPicture, dark: isDark),
        onTap: () => context.go(AppRoutes.mindPicture),
      ),
      (
        label: 'Speak / Caregiver SOS',
        subtitle: 'Open ICE dialer or SharedContext',
        icon: Icons.sos_rounded,
        color: tokens.negative,
        onTap: () => triggerCaregiverSos(ref, rate: settings.speechRate),
      ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(theme, isDark, system),
              const SizedBox(height: AppTokens.spaceL),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCols = constraints.maxWidth >= 520;
                  if (!twoCols) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < buttons.length; i++) ...[
                          _SimpleCareTile(
                            label: buttons[i].label,
                            subtitle: buttons[i].subtitle,
                            icon: buttons[i].icon,
                            color: buttons[i].color,
                            onTap: buttons[i].onTap,
                          ),
                          if (i < buttons.length - 1)
                            const SizedBox(height: AppTokens.spaceM),
                        ],
                      ],
                    );
                  }
                  const spacing = AppTokens.spaceM;
                  final tileWidth = (constraints.maxWidth - spacing) / 2;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final btn in buttons)
                        SizedBox(
                          width: tileWidth,
                          child: _SimpleCareTile(
                            label: btn.label,
                            subtitle: btn.subtitle,
                            icon: btn.icon,
                            color: btn.color,
                            onTap: btn.onTap,
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppTokens.spaceXL),
              SecondaryAction(
                label: 'Switch off Simple Care Mode',
                icon: Icons.grid_view_rounded,
                expand: true,
                onPressed: () => ref.read(settingsProvider.notifier).apply(
                      settings.copyWith(simpleCareMode: false),
                    ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                AppStrings.disclaimer,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAssistanceSheet(
    BuildContext context,
    bool isDark,
    List<ModelInfo> loadedModels,
  ) async {
    final hasVision = loadedModels.any((m) => m.moduleLabel == 'MindPicture');
    final hasGesture = loadedModels.any((m) => m.moduleLabel == 'GestureMind');

    final options = [
      (
        path: AppRoutes.gestureMind,
        title: AppStrings.gestureMind,
        subtitle: hasGesture
            ? 'Live camera · 11 generic hand gestures (not ISL)'
            : 'Gesture model manifest missing from bundle',
        icon: Icons.back_hand_outlined,
      ),
      (
        path: AppRoutes.mindPicture,
        title: AppStrings.mindPicture,
        subtitle: hasVision
            ? 'EfficientDet-Lite0 · 80 COCO object detection + speech'
            : 'Object detection asset missing from bundle',
        icon: Icons.visibility_outlined,
      ),
      (
        path: AppRoutes.sharedContext,
        title: AppStrings.sharedContext,
        subtitle: 'Live speech-to-text, editable draft, and spoken output',
        icon: Icons.forum_outlined,
      ),
    ];

    await showAppSheet<void>(
      context: context,
      title: 'Start Assistance',
      children: [
        for (final opt in options)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTokens.spaceS),
            child: AppCard(
              padding: AppTokens.spaceL,
              accentColor: AppTokens.moduleAccent(opt.path, dark: isDark),
              semanticLabel: '${opt.title}: ${opt.subtitle}',
              onTap: () {
                Navigator.of(context).pop();
                context.go(opt.path);
              },
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppTokens.moduleAccent(opt.path, dark: isDark)
                          .withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                    ),
                    child: Icon(
                      opt.icon,
                      color: AppTokens.moduleAccent(opt.path, dark: isDark),
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(opt.title, style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          opt.subtitle,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.arrow_forward_rounded, size: 18),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _systemAndModels(
    ThemeData theme,
    bool isDark,
    AsyncValue<SystemStatusSnapshot> system,
    AsyncValue<List<ModelInfo>> models,
  ) {
    final tokens = AppTokens.of(dark: isDark);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        system.when(
          loading: () => const AppCard(
            padding: AppTokens.spaceL,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => AppCard(
            child: Text('Could not check system permissions: $error'),
          ),
          data: (snap) => LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 600;
              final rows = [
                (
                  icon: Icons.videocam_outlined,
                  label: 'Camera',
                  value: _permText(snap.camera),
                  tone: _permTone(snap.camera),
                ),
                (
                  icon: Icons.mic_none_rounded,
                  label: 'Microphone',
                  value: _permText(snap.microphone),
                  tone: _permTone(snap.microphone),
                ),
                (
                  icon: Icons.cloud_off_rounded,
                  label: 'Offline mode',
                  value: snap.offlineReady
                      ? '${snap.bundledModelCount} models local'
                      : 'Unavailable',
                  tone: snap.offlineReady ? StatusTone.success : StatusTone.warning,
                ),
              ];
              if (narrow) {
                return AppCard(
                  padding: AppTokens.spaceL,
                  child: Column(
                    children: [
                      for (var i = 0; i < rows.length; i++) ...[
                        Row(
                          children: [
                            Icon(rows[i].icon, size: 20, color: tokens.accent),
                            const SizedBox(width: AppTokens.spaceM),
                            Expanded(
                              child: Text(rows[i].label, style: theme.textTheme.titleSmall),
                            ),
                            StatusPill(label: rows[i].value, tone: rows[i].tone),
                          ],
                        ),
                        if (i < rows.length - 1) ...[
                          const SizedBox(height: AppTokens.spaceM),
                          const Divider(),
                          const SizedBox(height: AppTokens.spaceM),
                        ],
                      ],
                    ],
                  ),
                );
              }
              return Row(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    Expanded(
                      child: _StatusTile(
                        icon: rows[i].icon,
                        label: rows[i].label,
                        value: rows[i].value,
                        tone: rows[i].tone,
                      ),
                    ),
                    if (i < rows.length - 1) const SizedBox(width: AppTokens.spaceM),
                  ],
                ],
              );
            },
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.memory_rounded, size: 20, color: tokens.accent),
                  const SizedBox(width: AppTokens.spaceS),
                  Expanded(
                    child: Text('Bundled models', style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    'Verified from assets',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceL),
              models.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Text('Could not read bundled models: $error'),
                data: (items) {
                  if (items.isEmpty) {
                    return const Text('No bundled models found in this build.');
                  }
                  return Column(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        _ModelRow(model: items[i], isDark: isDark),
                        if (i < items.length - 1) ...[
                          const SizedBox(height: AppTokens.spaceM),
                          const Divider(),
                          const SizedBox(height: AppTokens.spaceM),
                        ],
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _allModulesGrid(
    ThemeData theme,
    bool isDark,
    AsyncValue<List<ModelInfo>> models,
  ) {
    final loaded = models.value ?? const <ModelInfo>[];
    final hasGesture = loaded.any((m) => m.moduleLabel == 'GestureMind');
    final hasVision = loaded.any((m) => m.moduleLabel == 'MindPicture');
    final hasBio = loaded.any((m) => m.moduleLabel == 'BioSense');

    final modules = [
      (
        path: AppRoutes.gestureMind,
        title: AppStrings.gestureMind,
        subtitle: '11 generic single-hand gestures via camera & MediaPipe (not ISL)',
        icon: Icons.back_hand_outlined,
        status: hasGesture ? 'Ready · 93.9%' : 'Model missing',
        tone: hasGesture ? StatusTone.success : StatusTone.warning,
      ),
      (
        path: AppRoutes.mindPicture,
        title: AppStrings.mindPicture,
        subtitle: 'On-device EfficientDet-Lite0 object detection with spoken descriptions',
        icon: Icons.visibility_outlined,
        status: hasVision ? '80 COCO objects' : 'Model missing',
        tone: hasVision ? StatusTone.info : StatusTone.warning,
      ),
      (
        path: AppRoutes.sharedContext,
        title: AppStrings.sharedContext,
        subtitle: 'Live speech-to-text, editable transcript, and text-to-speech dialogue',
        icon: Icons.forum_outlined,
        status: 'Speech + Text',
        tone: StatusTone.success,
      ),
      (
        path: AppRoutes.safePath,
        title: AppStrings.safePath,
        subtitle: 'MiDaS v2.1 Small relative disparity (never metric distance)',
        icon: Icons.explore_outlined,
        status: 'Experimental',
        tone: StatusTone.warning,
      ),
      (
        path: AppRoutes.visualMemory,
        title: AppStrings.visualMemory,
        subtitle: 'Remember where and when an object was last observed locally',
        icon: Icons.psychology_outlined,
        status: 'Local only',
        tone: StatusTone.info,
      ),
      (
        path: AppRoutes.bioSense,
        title: AppStrings.bioSense,
        subtitle:
            'Living-being detection, counting, anonymous tracking, VAD & experimental ESC-50 audio',
        icon: Icons.graphic_eq_outlined,
        status: hasBio ? 'Experimental' : 'Model missing',
        tone: StatusTone.warning,
      ),
      (
        path: AppRoutes.researchLab,
        title: AppStrings.researchLab,
        subtitle: 'Real training splits, accuracy, Macro-F1, and confusion matrices',
        icon: Icons.science_outlined,
        status: 'Real reports',
        tone: StatusTone.success,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 960 ? 3 : width >= 600 ? 2 : 1;
        if (columns == 1) {
          return Column(
            children: [
              for (var i = 0; i < modules.length; i++) ...[
                _ModuleCard(module: modules[i], isDark: isDark),
                if (i < modules.length - 1) const SizedBox(height: AppTokens.spaceM),
              ],
            ],
          );
        }

        const spacing = AppTokens.spaceM;
        final itemWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final mod in modules)
              SizedBox(
                width: itemWidth,
                child: _ModuleCard(module: mod, isDark: isDark),
              ),
          ],
        );
      },
    );
  }

  Widget _recentActivity(
    ThemeData theme,
    bool isDark,
    AsyncValue<List<ActivityEntry>> activity,
    List<AppEvent> appEvents,
  ) {
    return activity.when(
      loading: () => const AppCard(
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => AppCard(
        child: Text('Could not load saved local activity: $error'),
      ),
      data: (items) {
        if (items.isEmpty && appEvents.isEmpty) {
          return AppCard(
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.history_rounded, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: AppTokens.spaceM),
                Expanded(
                  child: Text(
                    'No persisted observations or messages on disk yet. Items saved in VisualMemory or SharedContext local storage will appear here.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final visibleEvents = appEvents.take(5).toList(growable: false);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (items.isNotEmpty)
              AppCard(
                padding: AppTokens.spaceS,
                child: Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      ListTile(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AppTokens.moduleAccent(items[i].routePath, dark: isDark)
                                .withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            items[i].routePath == AppRoutes.visualMemory
                                ? Icons.psychology_outlined
                                : Icons.forum_outlined,
                            size: 20,
                            color: AppTokens.moduleAccent(items[i].routePath, dark: isDark),
                          ),
                        ),
                        title: Text(
                          items[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${items[i].moduleLabel} · ${items[i].subtitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          _formatTime(items[i].timestamp),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        onTap: () => context.go(items[i].routePath),
                      ),
                      if (i < items.length - 1) const Divider(height: 1),
                    ],
                  ],
                ),
              ),
            if (items.isNotEmpty && visibleEvents.isNotEmpty)
              const SizedBox(height: AppTokens.spaceM),
            if (visibleEvents.isNotEmpty)
              AppCard(
                padding: AppTokens.spaceS,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppTokens.spaceM,
                        AppTokens.spaceS,
                        AppTokens.spaceM,
                        AppTokens.spaceXS,
                      ),
                      child: Text(
                        'Session event log & provenance',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    for (var i = 0; i < visibleEvents.length; i++) ...[
                      _appEventTile(theme, isDark, visibleEvents[i]),
                      if (i < visibleEvents.length - 1) const Divider(height: 1),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _appEventTile(ThemeData theme, bool isDark, AppEvent event) {
    final routePath = switch (event.sourceModule.toLowerCase()) {
      'gesturemind' || 'isl' => AppRoutes.gestureMind,
      'mindpicture' => AppRoutes.mindPicture,
      'sharedcontext' => AppRoutes.sharedContext,
      'visualmemory' => AppRoutes.visualMemory,
      'biosense' => AppRoutes.bioSense,
      'safepath' => AppRoutes.safePath,
      _ => AppRoutes.dashboard,
    };
    final accent = AppTokens.moduleAccent(routePath, dark: isDark);
    final provenance = event.userConfirmed
        ? 'Confirmed'
        : event.uncertain
            ? 'Uncertain'
            : 'Local event';
    final modelSuffix =
        event.modelVersion != null && event.modelVersion!.isNotEmpty
            ? ' · ${event.modelVersion}'
            : '';
    return ListTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.timeline_outlined, size: 20, color: accent),
      ),
      title: Text(
        event.summary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${event.sourceModule} · ${event.eventType} · $provenance$modelSuffix',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        _formatTime(event.timestamp),
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: routePath == AppRoutes.dashboard ? null : () => context.go(routePath),
    );
  }

  static String _permText(DevicePermissionState state) => switch (state) {
        DevicePermissionState.granted => 'Granted',
        DevicePermissionState.notRequested => 'Ask on use',
        DevicePermissionState.denied => 'Denied',
        DevicePermissionState.unavailable => 'Desktop/Web',
      };

  static StatusTone _permTone(DevicePermissionState state) => switch (state) {
        DevicePermissionState.granted => StatusTone.success,
        DevicePermissionState.notRequested => StatusTone.info,
        DevicePermissionState.denied => StatusTone.error,
        DevicePermissionState.unavailable => StatusTone.neutral,
      };

  static String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _SimpleCareTile extends StatelessWidget {
  const _SimpleCareTile({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '$label. $subtitle',
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
          child: Container(
            constraints: const BoxConstraints(minHeight: 124),
            padding: const EdgeInsets.all(AppTokens.spaceL),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              border: Border.all(color: color, width: 2),
              color: color.withValues(alpha: 0.10),
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                  ),
                  child: Icon(icon, size: 32, color: color),
                ),
                const SizedBox(width: AppTokens.spaceL),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppTokens.spaceXS),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, size: 24, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroQuickChip extends StatelessWidget {
  const _HeroQuickChip({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: theme.colorScheme.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          child: Container(
            constraints: const BoxConstraints(minHeight: AppTokens.minTouchTarget),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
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

class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.tone,
  });

  final IconData icon;
  final String label;
  final String value;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: AppTokens.spaceL,
      child: Row(
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.primary),
          const SizedBox(width: AppTokens.spaceM),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                StatusPill(label: value, tone: tone),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({required this.model, required this.isDark});

  final ModelInfo model;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = AppTokens.moduleAccent(
      model.moduleLabel == 'GestureMind'
          ? AppRoutes.gestureMind
          : model.moduleLabel == 'MindPicture'
              ? AppRoutes.mindPicture
              : AppRoutes.bioSense,
      dark: isDark,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (model.moduleLabel.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        model.moduleLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    model.name,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${model.labels} classes · ${model.version}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (model.assetNote != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      model.assetNote!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppTokens.spaceS),
            Text(
              model.accuracy == null
                  ? 'Bundled'
                  : '${(model.accuracy! * 100).toStringAsFixed(2)}%',
              style: theme.textTheme.titleLarge?.copyWith(color: accent),
            ),
          ],
        ),
        if (model.macroF1 != null) ...[
          const SizedBox(height: AppTokens.spaceS),
          ConfidenceMeter(
            value: model.macroF1!,
            label: 'Macro-F1 (held-out test)',
            uncertain: model.isExperimental && model.macroF1! < 0.5,
            uncertainMessage: 'Experimental baseline — research-only animal sound model.',
          ),
        ],
      ],
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.module,
    required this.isDark,
  });

  final ({
    String path,
    String title,
    String subtitle,
    IconData icon,
    String status,
    StatusTone tone,
  }) module;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = AppTokens.moduleAccent(module.path, dark: isDark);

    return AppCard(
      padding: AppTokens.spaceL,
      accentColor: accent,
      semanticLabel: '${module.title}: ${module.subtitle}. Status ${module.status}',
      onTap: () => context.go(module.path),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(module.icon, color: accent, size: 22),
              ),
              const Spacer(),
              StatusPill(label: module.status, tone: module.tone),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          Text(module.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceXS),
          Text(
            module.subtitle,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          Row(
            children: [
              Text(
                'Open module',
                style: theme.textTheme.labelLarge?.copyWith(color: accent),
              ),
              const SizedBox(width: 4),
              Icon(Icons.arrow_forward_rounded, size: 16, color: accent),
            ],
          ),
        ],
      ),
    );
  }
}
