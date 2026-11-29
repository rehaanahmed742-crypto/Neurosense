import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/voice_feedback.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../domain/depth_estimator.dart';
import 'safepath_controller.dart';

class SafePathScreen extends ConsumerStatefulWidget {
  const SafePathScreen({super.key, this.controller});

  final SafePathController? controller;

  @override
  ConsumerState<SafePathScreen> createState() => _SafePathScreenState();
}

class _SafePathScreenState extends ConsumerState<SafePathScreen> {
  late final SafePathController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? SafePathController();
    _ownsController = widget.controller == null;
    _controller.addListener(_changed);
    if (_controller.status == SafePathStatus.idle) {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _speakSummary() async {
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await AppVoice.speakNow(_controller.voiceSummary(), rate: rate);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;

    ref.listen<String?>(pendingSafePathActionProvider, (previous, next) {
      if (next == null || next == previous) return;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _controller.initialize();
        switch (next) {
          case 'wake':
            await AppVoice.speakNow('Assistant awake. Say a command.');
            break;
          case 'describe':
            await _controller.describeSurroundings(hint: 'what is around me');
            break;
          case 'readBook':
            await _controller.readBookText();
            break;
          case 'scan':
            await _controller.scanSurroundings();
            break;
        }
        if (mounted) {
          ref.read(pendingSafePathActionProvider.notifier).state = null;
        }
      });
    });

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.explore_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(
                    child: Text('SafePath', style: theme.textTheme.headlineMedium),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              Wrap(
                spacing: AppTokens.spaceS,
                runSpacing: AppTokens.spaceS,
                children: [
                  StatusPill(
                    label: _controller.metricDepthActive
                        ? 'Experimental metric depth (metres)'
                        : 'Experimental — relative depth only',
                    tone: StatusTone.warning,
                  ),
                  StatusPill(
                    label: _statusLabel(status),
                    tone: status == SafePathStatus.result || status == SafePathStatus.ready
                        ? StatusTone.info
                        : StatusTone.neutral,
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceL),
              _safetyBanner(theme),
              const SizedBox(height: AppTokens.spaceL),
              _visionCard(theme),
              const SizedBox(height: AppTokens.spaceL),
              _workspaceContent(theme, status),
              const SizedBox(height: AppTokens.spaceXL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Important limits', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppTokens.spaceS),
                    Text(
                      _controller.metricDepthActive
                          ? '• Metric metres are model estimates, not measured '
                              'distance and not a safety guarantee.'
                          : '• Relative inverse disparity is NOT calibrated '
                              'distance in meters or feet.',
                    ),
                    const Text(
                      '• Known failure modes: low lighting, glass doors, mirrors, uniform walls, and drop-offs (stairs/curbs).',
                    ),
                    const Text(
                      '• Never a guarantee of a safe path or collision prevention.',
                    ),
                    const Text(
                      '• Does not replace a white cane, guide dog, or other mobility aid.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              SecondaryAction(
                label: 'How it works',
                icon: Icons.info_outline,
                expand: true,
                onPressed: () => _showDetailsSheet(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _visionCard(ThemeData theme) {
    final description = _controller.lastSceneDescription;
    final book = _controller.lastBookText;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Analyze surroundings & read books',
              style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceS),
          const Text(
            'Say "open vision", "what is around me", or "read this book" after '
            'shaking your phone. The assistant analyzes the camera view and '
            'speaks the result. Results are drafts — keep using your mobility aid.',
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: _controller.visionBusy
                    ? 'Analyzing…'
                    : 'Describe surroundings',
                icon: Icons.visibility_outlined,
                onPressed: _controller.visionBusy
                    ? null
                    : () => unawaited(
                          _controller.describeSurroundings(
                            hint: 'what is around me',
                          ),
                        ),
              ),
              SecondaryAction(
                label: _controller.visionBusy ? 'Reading…' : 'Read book / text',
                icon: Icons.menu_book_outlined,
                onPressed: _controller.visionBusy
                    ? null
                    : () => unawaited(_controller.readBookText()),
              ),
              StatusPill(
                label: _controller.visionStatus,
                tone: _controller.visionStatus == 'danger'
                    ? StatusTone.warning
                    : StatusTone.info,
              ),
            ],
          ),
          if (description != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(description.description),
            if (description.hazards.isNotEmpty)
              Text(
                'Hazards: ${description.hazards.take(3).join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
          ],
          if (book != null && book.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(book, maxLines: 6, overflow: TextOverflow.ellipsis),
          ],
        ],
      ),
    );
  }

  String _statusLabel(SafePathStatus status) {
    final metric = _controller.metricDepthActive;
    return switch (status) {
      SafePathStatus.idle => 'Paused',
      SafePathStatus.initializing =>
        metric ? 'Loading metric depth…' : 'Loading MiDaS…',
      SafePathStatus.ready => metric
          ? 'Metric depth ready (${_controller.sceneMode})'
          : 'MiDaS v2.1 Small ready',
      SafePathStatus.scanning =>
        metric ? 'Measuring distances…' : 'Estimating relative depth…',
      SafePathStatus.result =>
        metric ? 'Metric scan ready (metres)' : 'Relative depth scan ready',
      SafePathStatus.error => 'Attention needed',
      SafePathStatus.unsupported => 'Android camera required',
    };
  }

  Widget _safetyBanner(ThemeData theme) {
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: theme.colorScheme.tertiary),
          const SizedBox(width: AppTokens.spaceM),
          Expanded(
            child: Text(
              _controller.metricDepthActive
                  ? 'Supplementary metric depth estimates (Depth Anything V2 '
                      '${_controller.sceneMode == 'outdoor' ? 'VKITTI' : 'Hypersim'} Small). '
                      'Metres are approximate and unvalidated; glass, mirrors, thin '
                      'poles and drop-offs may be missed. Keep using your white cane, '
                      'guide dog, or established mobility aid.'
                  : 'Supplementary relative-depth awareness only (MiDaS v2.1 Small). '
                      'Warns about possible stairs or drop-offs using relative cues, but '
                      'cannot measure meters or reliably see glass. Keep using your white '
                      'cane, guide dog, or established mobility aid.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }

  Widget _workspaceContent(ThemeData theme, SafePathStatus status) {
    if (status == SafePathStatus.error && _controller.errorCode == 'permission') {
      return PermissionState(
        title: 'Camera permission needed',
        message: _controller.errorMessage ??
            'SafePath needs camera access to run on-device depth scans.',
        onRequest: _controller.initialize,
        onOpenSettings: openAppSettings,
      );
    }
    if (status == SafePathStatus.error) {
      return ErrorState(
        message: _controller.errorMessage ?? 'Depth scan failed.',
        onRetry: _controller.initialize,
      );
    }
    if (status == SafePathStatus.unsupported) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('On-device depth estimation', style: theme.textTheme.titleMedium),
            const SizedBox(height: AppTokens.spaceS),
            Text(
              _controller.errorMessage ??
                  'Live camera depth estimation runs on Android hardware using a bundled TFLite model.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      );
    }
    if (status == SafePathStatus.initializing) {
      return LoadingState(
        message: _controller.metricDepthActive
            ? 'Loading camera and metric depth model…'
            : 'Loading camera and MiDaS v2.1 Small TFLite…',
      );
    }

    final isScanning = status == SafePathStatus.scanning;
    final result = _controller.latestResult;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _previewOrHeatmap(theme, result, isScanning),
        if (isScanning) ...[
          const SizedBox(height: AppTokens.spaceS),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: AppTokens.spaceL),
        Wrap(
          spacing: AppTokens.spaceS,
          runSpacing: AppTokens.spaceS,
          children: [
            if (status == SafePathStatus.idle)
              PrimaryAction(
                label: 'Start depth camera',
                icon: Icons.play_arrow,
                onPressed: _controller.initialize,
              )
            else
              PrimaryAction(
                label: 'Scan surroundings',
                icon: Icons.sensors,
                onPressed: (status == SafePathStatus.ready || status == SafePathStatus.result)
                    ? () => _controller.scanSurroundings()
                    : null,
              ),
            if (result != null)
              SecondaryAction(
                label: 'Read summary aloud',
                icon: Icons.volume_up,
                onPressed: _speakSummary,
              ),
            if (result != null)
              SecondaryAction(
                label: 'Clear',
                icon: Icons.clear,
                onPressed: _controller.clear,
              ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceM),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceS),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Scene model', style: theme.textTheme.titleSmall),
                    const SizedBox(height: AppTokens.spaceXS),
                    Wrap(
                      spacing: AppTokens.spaceS,
                      children: [
                        FilterChip(
                          label: const Text('Indoor · Hypersim'),
                          selected: _controller.sceneMode == 'indoor',
                          onSelected: (_) => unawaited(
                            _controller.setSceneMode('indoor'),
                          ),
                        ),
                        FilterChip(
                          label: const Text('Outdoor · VKITTI'),
                          selected: _controller.sceneMode == 'outdoor',
                          onSelected: (_) => unawaited(
                            _controller.setSceneMode('outdoor'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Continuous scan (~2.2 s)'),
                subtitle: const Text('Auto-starts on Android; stops automatically on backgrounding'),
                value: _controller.intervalScanEnabled,
                onChanged: (status == SafePathStatus.ready || status == SafePathStatus.result)
                    ? _controller.setIntervalScan
                    : null,
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vibration alert on closer obstacles'),
                subtitle: const Text('Hardware vibration pulse for left, center, or right obstacles'),
                value: _controller.hapticAlertEnabled,
                onChanged: _controller.setHapticAlert,
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Audible alert tone (beeps)'),
                subtitle: const Text('Urgent accessibility tone when closer obstacles are detected'),
                value: _controller.soundAlertEnabled,
                onChanged: _controller.setSoundAlert,
              ),
            ],
          ),
        ),
        if (result != null) ...[
          const SizedBox(height: AppTokens.spaceL),
          _zoneCard(theme, result),
        ],
      ],
    );
  }

  Widget _previewOrHeatmap(
    ThemeData theme,
    DepthEstimationResult? result,
    bool isScanning,
  ) {
    final cam = _controller.previewController;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTokens.radiusCard),
      child: Container(
        color: theme.colorScheme.surfaceContainerHighest,
        constraints: const BoxConstraints(minHeight: 220, maxHeight: 320),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (result != null)
              AspectRatio(
                aspectRatio: 1.0,
                child: CustomPaint(
                  painter: _DisparityHeatmapPainter(
                    width: result.width,
                    height: result.height,
                    grid: result.disparityGrid,
                    minVal: result.zoneSummary.minDisparity,
                    maxVal: result.zoneSummary.maxDisparity,
                  ),
                ),
              )
            else if (cam is CameraController && cam.value.isInitialized)
              AspectRatio(
                aspectRatio: cam.value.aspectRatio > 0 ? 1 / cam.value.aspectRatio : 3 / 4,
                child: RepaintBoundary(child: CameraPreview(cam)),
              )
            else
              SizedBox(
                height: 220,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.sensors, size: 42),
                      const SizedBox(height: AppTokens.spaceS),
                      Text(
                        _controller.metricDepthActive
                            ? 'Camera preview ready for metric depth scan'
                            : 'Camera preview ready for relative depth scan',
                      ),
                    ],
                  ),
                ),
              ),
            if (isScanning)
              Positioned(
                top: AppTokens.spaceM,
                left: AppTokens.spaceM,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTokens.spaceM,
                    vertical: AppTokens.spaceS,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                  ),
                  child: Text(
                    _controller.metricDepthActive
                        ? 'Measuring metric depth (${_controller.sceneMode})…'
                        : 'Running MiDaS v2.1 Small…',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _zoneCard(ThemeData theme, DepthEstimationResult result) {
    final summary = result.zoneSummary;
    final metric = result.metricSummary;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  summary.dominantZoneLabel(),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              StatusPill(
                label: result.isUncertain
                    ? 'Uncertain cue'
                    : (metric != null ? 'Metric cue' : 'Relative cue'),
                tone: result.isUncertain ? StatusTone.warning : StatusTone.info,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Text(_controller.voiceSummary(), style: theme.textTheme.bodyMedium),
          if (metric != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Estimated distance — left ${metric.leftMeters.toStringAsFixed(2)} m · '
              'center ${metric.centerMeters.toStringAsFixed(2)} m · '
              'right ${metric.rightMeters.toStringAsFixed(2)} m · '
              'nearest ${metric.nearestMeters.toStringAsFixed(2)} m',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (_controller.latestObstacles.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceM),
            Text(
              'Identified foreground obstacles',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppTokens.spaceXS),
            Wrap(
              spacing: AppTokens.spaceS,
              runSpacing: AppTokens.spaceXS,
              children: [
                for (final obs in _controller.latestObstacles)
                  StatusPill(
                    label: SafePathController.formatObstacleLabel(
                      obs,
                      _controller.latestImageWidth,
                    ),
                    tone: StatusTone.warning,
                    icon: Icons.warning_amber_rounded,
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          ConfidenceMeter(label: 'Left relative prominence', value: summary.leftP90),
          const SizedBox(height: AppTokens.spaceS),
          ConfidenceMeter(label: 'Center relative prominence', value: summary.centerP90),
          const SizedBox(height: AppTokens.spaceS),
          ConfidenceMeter(label: 'Right relative prominence', value: summary.rightP90),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            'Inference: ${result.inferenceMs} ms · Disparity range: '
            '${summary.dynamicRange.toStringAsFixed(1)} · '
            'Luma: ${(result.meanLuma * 100).toStringAsFixed(0)}%',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _showDetailsSheet(BuildContext context) {
    return showAppSheet<void>(
      context: context,
      title: 'SafePath depth behaviour',
      children: [
        Text(
          'SafePath prefers Depth Anything V2 Small metric TFLite locally on your '
          'device: Hypersim for indoor scenes and VKITTI for outdoor scenes. It '
          'produces approximate metre estimates for left, center, and right '
          'regions. MiDaS v2.1 Small remains as a relative-depth fallback.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Text(
          'Metres are model estimates, not measured distance. It cannot reliably '
          'detect glass, mirrors, thin poles, downward stairs, or curbs, and '
          'remains strictly supplementary to established mobility aids.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}

class _DisparityHeatmapPainter extends CustomPainter {
  const _DisparityHeatmapPainter({
    required this.width,
    required this.height,
    required this.grid,
    required this.minVal,
    required this.maxVal,
  });

  final int width;
  final int height;
  final List<double> grid;
  final double minVal;
  final double maxVal;

  @override
  void paint(Canvas canvas, Size size) {
    if (width <= 0 || height <= 0 || grid.length != width * height) return;
    final cellW = size.width / width;
    final cellH = size.height / height;
    final range = maxVal - minVal;
    final paint = Paint()..style = PaintingStyle.fill;

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final raw = grid[y * width + x];
        final t = range > 1e-6 ? ((raw - minVal) / range).clamp(0.0, 1.0) : 0.0;
        // Cool deep navy for distant background -> cyan -> warm amber for closer surfaces.
        paint.color = Color.lerp(
          const Color(0xFF0F172A),
          t > 0.65 ? const Color(0xFFF59E0B) : const Color(0xFF22D3EE),
          t,
        )!;
        canvas.drawRect(
          Rect.fromLTWH(x * cellW, y * cellH, cellW + 0.5, cellH + 0.5),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DisparityHeatmapPainter old) =>
      old.grid != grid || old.width != width || old.height != height;
}
