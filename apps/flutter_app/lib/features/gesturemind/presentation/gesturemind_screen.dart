import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/voice_feedback.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/inference/mlp_engine.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/confidence_meter.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../../../../shared/widgets/state_view.dart';
import 'gesturemind_controller.dart';
import 'preview_transform.dart';

const _supportedGestures = [
  'call', 'fist', 'four', 'like', 'no_gesture', 'ok', 'one', 'palm', 'stop', 'three', 'two_up',
];

class GestureMindScreen extends ConsumerStatefulWidget {
  const GestureMindScreen({super.key, this.controller});

  final GestureMindController? controller;

  @override
  ConsumerState<GestureMindScreen> createState() => _GestureMindScreenState();
}

class _GestureMindScreenState extends ConsumerState<GestureMindScreen> {
  late final GestureMindController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? GestureMindController();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    unawaited(AppVoice.stop());
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _speak() async {
    final prediction = _controller.prediction;
    if (prediction == null || prediction.unknown) return;
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await AppVoice.speakNow(
      prediction.label.replaceAll('_', ' '),
      rate: rate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;
    final camera = _controller.camera;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (textScale > 1.3 || constraints.maxHeight < 520) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(theme, status),
                _buildScrollableContent(theme, status, camera),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(theme, status),
            Expanded(child: _buildContent(theme, status, camera)),
          ],
        );
      },
    );
  }

  Widget _buildScrollableContent(
    ThemeData theme,
    GestureMindStatus status,
    CameraController? camera,
  ) {
    if (status != GestureMindStatus.running ||
        camera == null ||
        !camera.value.isInitialized) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: _buildContent(theme, status, camera),
      );
    }
    final prediction = _controller.prediction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 240,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _preview(theme, camera),
          ),
        ),
        const SizedBox(height: 12),
        _predictionPanel(theme, prediction, scrollable: false),
      ],
    );
  }

  Widget _buildHeader(ThemeData theme, GestureMindStatus status) {
    final buttonLabel = switch (status) {
      GestureMindStatus.running => 'Stop camera',
      GestureMindStatus.starting => 'Starting…',
      GestureMindStatus.stopping => 'Stopping…',
      _ => 'Start camera',
    };
    final enabled = status != GestureMindStatus.starting && status != GestureMindStatus.stopping;
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('GestureMind', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          '10 active generic single-hand gestures (+ no_gesture negative class) — not ISL or ASL translation.',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
    final action = PrimaryAction(
      label: buttonLabel,
      icon: status == GestureMindStatus.running ? Icons.stop : Icons.play_arrow,
      onPressed: !enabled
          ? null
          : () => status == GestureMindStatus.running
              ? _controller.stop()
              : _controller.start(),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          if (constraints.maxWidth < 520 || textScale > 1.3) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 10),
                action,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 12),
              action,
            ],
          );
        },
      ),
    );
  }

  Widget _buildContent(ThemeData theme, GestureMindStatus status, CameraController? camera) {
    if (status == GestureMindStatus.unsupported) {
      return _statusCard(
        theme,
        icon: Icons.block,
        title: 'Not available on this platform',
        body: _controller.errorMessage ?? 'GestureMind camera recognition is Android-only in this build.',
      );
    }
    if (status == GestureMindStatus.error && _controller.errorCode == 'permission') {
      return PermissionState(
        title: 'Camera permission needed',
        message: _controller.errorMessage ?? 'GestureMind needs camera access to detect gestures.',
        onRequest: _controller.start,
        onOpenSettings: openAppSettings,
      );
    }
    if (status == GestureMindStatus.error) {
      return ErrorState(
        message: _controller.errorMessage ?? 'The camera pipeline failed to start.',
        onRetry: _controller.start,
      );
    }
    if (status == GestureMindStatus.starting) {
      return const LoadingState(message: 'Preparing camera and hand detection…');
    }
    if (camera == null || !camera.value.isInitialized) {
      return EmptyState(
        icon: Icons.videocam_outlined,
        title: 'Ready when you are',
        message: 'Start the camera to see gestures. Frames are processed on this device and never uploaded.',
        actionLabel: 'Start camera',
        onAction: _controller.start,
      );
    }

    final prediction = _controller.prediction;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          // Portrait phones: the camera fills the available height, the
          // prediction panel sits underneath in its own scroll area.
          return Column(
            children: [
              Expanded(flex: 7, child: _preview(theme, camera)),
              Expanded(flex: 4, child: _predictionPanel(theme, prediction)),
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 7, child: _preview(theme, camera)),
            Expanded(flex: 5, child: _predictionPanel(theme, prediction)),
          ],
        );
      },
    );
  }

  Widget _statusCard(ThemeData theme, {required IconData icon, required String title, required String body}) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 44, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(body, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ThemeData theme, CameraController camera) {
    final viewportSize = MediaQuery.sizeOf(context);
    final fallbackFrame = camera.value.previewSize ??
        (viewportSize.height > viewportSize.width &&
                (_controller.frameRotation % 180 == 0)
            ? const Size(480, 640)
            : const Size(640, 480));
    final frame = _controller.frameSize ?? fallbackFrame;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spaceS),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewSize = constraints.biggest;
            // One cover-fit calculation drives BOTH the preview placement and
            // the landmark overlay, so they cannot drift apart.
            final transform = PreviewTransform.fit(
              frameSize: frame,
              rotationDegrees: _controller.frameRotation,
              viewSize: viewSize,
              mirror: _controller.frameMirrored,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: transform.previewRect(viewSize),
                  child: CameraPreview(camera),
                ),
                if (_controller.overlayLandmarks != null && _controller.frameSize != null)
                  CustomPaint(
                    painter: _LandmarksPainter(
                      landmarks: _controller.overlayLandmarks!,
                      transform: transform,
                    ),
                  ),
                Positioned(
                  right: AppTokens.spaceM,
                  top: AppTokens.spaceM,
                  child: IconAction(
                    icon: Icons.cameraswitch,
                    label: 'Switch front or back camera',
                    onPressed: _controller.canSwitchCamera ? _controller.switchCamera : null,
                  ),
                ),
                Positioned(
                  left: AppTokens.spaceM,
                  bottom: AppTokens.spaceM,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceM,
                      vertical: AppTokens.spaceS,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                    ),
                    child: Text(
                      _controller.handCount == 1
                          ? '1 hand detected'
                          : _controller.handCount == 0
                              ? 'No hand detected'
                              : 'Two hands detected — single-hand gestures only',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _predictionPanel(
    ThemeData theme,
    GesturePrediction? prediction, {
    bool scrollable = true,
  }) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Prediction', style: theme.textTheme.titleLarge),
                const SizedBox(height: 14),
                if (prediction == null) ...[
                  Text('Waiting for a hand…', style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 8),
                  Text(
                    'Show one open hand to the camera. 10 active generic single-hand gestures '
                    '(+ no_gesture negative class) — not ISL or ASL translation.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: AppTokens.spaceS),
                  Wrap(
                    spacing: AppTokens.spaceXS,
                    runSpacing: AppTokens.spaceXS,
                    children: [
                      for (final label in _supportedGestures)
                        Chip(
                          label: Text(label),
                          labelStyle: theme.textTheme.labelMedium,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SecondaryAction(
                        label: 'Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                        onPressed: _controller.cycleConfidenceThreshold,
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    prediction.unknown
                        ? 'No active gesture / Unknown'
                        : prediction.label.replaceAll('_', ' '),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: prediction.unknown ? theme.colorScheme.error : theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (prediction.unknown)
                    StatusPill(
                      label: prediction.isNegativeClass
                          ? 'No active gesture (no_gesture)'
                          : 'Below ${(prediction.threshold * 100).toStringAsFixed(0)}% threshold',
                      tone: StatusTone.warning,
                    ),
                  const SizedBox(height: 10),
                  ConfidenceMeter(
                    value: prediction.confidence,
                    uncertain: prediction.unknown,
                    uncertainMessage: prediction.isNegativeClass
                        ? 'Hand detected with no active target gesture.'
                        : 'Low confidence — the result is shown as uncertain.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    prediction.unknown
                        ? 'No confident target gesture detected. Show a clear single-hand gesture to enable speech.'
                        : 'Press “Speak” to hear this gesture read aloud.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      PrimaryAction(
                        label: 'Speak',
                        icon: Icons.volume_up,
                        onPressed: prediction.unknown ? null : _speak,
                      ),
                      SecondaryAction(
                        label: 'Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%',
                        onPressed: _controller.cycleConfidenceThreshold,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'HaGRIDv2 baseline: ${AppStrings.disclaimer}',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
    if (!scrollable) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: content,
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 20, 20),
      child: content,
    );
  }
}

class _LandmarksPainter extends CustomPainter {
  const _LandmarksPainter({
    required this.landmarks,
    required this.transform,
  });

  final List<NormalizedLandmark> landmarks;
  final PreviewTransform transform;

  static const _connections = [
    [0, 1], [1, 2], [2, 3], [3, 4],
    [0, 5], [5, 6], [6, 7], [7, 8],
    [0, 9], [9, 10], [10, 11], [11, 12],
    [0, 13], [13, 14], [14, 15], [15, 16],
    [0, 17], [17, 18], [18, 19], [19, 20],
    [5, 9], [9, 13], [13, 17],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (landmarks.length < 21) return;
    final point = <Offset>[for (final lm in landmarks) transform.map(lm.x, lm.y)];
    final paint = Paint()
      ..color = const Color(0xFF34D399)
      ..strokeWidth = 2;
    for (final pair in _connections) {
      canvas.drawLine(point[pair[0]], point[pair[1]], paint);
    }
    final dot = Paint()..color = const Color(0xFF7C5CFF);
    for (final offset in point) {
      canvas.drawCircle(offset, 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(_LandmarksPainter old) =>
      old.landmarks != landmarks || old.transform != transform;
}
