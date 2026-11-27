import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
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
  const GestureMindScreen({super.key});

  @override
  ConsumerState<GestureMindScreen> createState() => _GestureMindScreenState();
}

class _GestureMindScreenState extends ConsumerState<GestureMindScreen> {
  late final GestureMindController _controller;
  final FlutterTts _tts = FlutterTts();

  @override
  void initState() {
    super.initState();
    _controller = GestureMindController();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    _tts.stop();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _speak() async {
    final prediction = _controller.prediction;
    if (prediction == null || prediction.unknown) return;
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await _tts.setSpeechRate(rate);
    await _tts.speak(prediction.label);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;
    final camera = _controller.camera;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(theme, status),
        Expanded(child: _buildContent(theme, status, camera)),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('GestureMind', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text(
                  'Generic single-hand gestures — not ISL translation.',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          PrimaryAction(
            label: buttonLabel,
            icon: status == GestureMindStatus.running ? Icons.stop : Icons.play_arrow,
            onPressed: !enabled
                ? null
                : () => status == GestureMindStatus.running
                    ? _controller.stop()
                    : _controller.start(),
          ),
        ],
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
    final frame = _controller.frameSize ?? const Size(640, 480);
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

  Widget _predictionPanel(ThemeData theme, GesturePrediction? prediction) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 20, 20),
      child: Column(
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
                      'Show one open hand to the camera. The bundled model recognises '
                      'only these 11 generic gestures — it is not ISL or ASL translation.',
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
                  ] else ...[
                    Text(
                      prediction.unknown ? 'Unknown gesture' : prediction.label,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: prediction.unknown ? theme.colorScheme.error : theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (prediction.unknown)
                      StatusPill(
                        label: 'Below ${(prediction.threshold * 100).toStringAsFixed(0)}% threshold',
                        tone: StatusTone.warning,
                      ),
                    const SizedBox(height: 10),
                    ConfidenceMeter(
                      value: prediction.confidence,
                      uncertain: prediction.unknown,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      prediction.unknown
                          ? 'The model is not confident enough to name this gesture. Try again with a clearer pose.'
                          : 'Press “Speak” to hear this gesture read aloud.',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        PrimaryAction(
                          label: 'Speak',
                          icon: Icons.volume_up,
                          onPressed: prediction.unknown ? null : _speak,
                        ),
                        const SizedBox(width: 10),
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
      ),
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
