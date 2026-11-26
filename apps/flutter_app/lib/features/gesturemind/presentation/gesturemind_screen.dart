import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/inference/mlp_engine.dart';
import '../../../../shared/widgets/app_shell.dart';
import 'gesturemind_controller.dart';
import 'preview_transform.dart';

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
    await _tts.setSpeechRate(0.5);
    await _tts.speak(prediction.label);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;
    final camera = _controller.camera;

    return AppShell(
      selectedIndex: 1,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(theme, status),
            Expanded(child: _buildContent(theme, status, camera)),
          ],
        ),
      ),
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
          FilledButton(
            onPressed: !enabled
                ? null
                : () => status == GestureMindStatus.running ? _controller.stop() : _controller.start(),
            child: Text(buttonLabel),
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
    if (status == GestureMindStatus.error) {
      return _statusCard(
        theme,
        icon: Icons.error_outline,
        title: 'Camera unavailable',
        body: _controller.errorMessage ?? 'The camera pipeline failed to start.',
      );
    }
    if (status == GestureMindStatus.starting) {
      return _statusCard(
        theme,
        icon: Icons.hourglass_empty,
        title: 'Starting camera…',
        body: 'Requesting permission and loading the hand detection model.',
      );
    }
    if (camera == null || !camera.value.isInitialized) {
      return _statusCard(
        theme,
        icon: Icons.videocam_outlined,
        title: 'Camera preview',
        body: 'Press “Start camera”. The app asks for permission first and never records or uploads frames.',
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
      padding: const EdgeInsets.only(bottom: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Cover-fit the camera frame into the whole preview box so the
            // preview fills the available screen instead of being letterboxed.
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: frame.width,
                height: frame.height,
                child: CameraPreview(camera),
              ),
            ),
            if (_controller.overlayLandmarks != null && _controller.frameSize != null)
              CustomPaint(
                painter: _LandmarksPainter(
                  landmarks: _controller.overlayLandmarks!,
                  frameSize: _controller.frameSize!,
                  rotationDegrees: _controller.frameRotation,
                  mirror: _controller.frameMirrored,
                ),
              ),
            Positioned(
              right: 12,
              top: 12,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: IconButton(
                  onPressed: _controller.canSwitchCamera ? _controller.switchCamera : null,
                  icon: const Icon(Icons.cameraswitch, color: Colors.white),
                  tooltip: 'Switch front / back camera',
                ),
              ),
            ),
            Positioned(
              left: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(10),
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
                      'Show one open hand to the camera. Signs: call, fist, four, like, ok, one, palm, stop, three, two_up — plus no_gesture.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ] else ...[
                    Text(
                      prediction.unknown ? 'Unknown gesture' : prediction.label,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: prediction.unknown ? theme.colorScheme.error : theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: prediction.confidence,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Confidence ${(prediction.confidence * 100).toStringAsFixed(1)}%'
                      '${prediction.unknown ? ' — below the ${(prediction.threshold * 100).toStringAsFixed(0)}% threshold' : ''}',
                      style: theme.textTheme.bodyMedium,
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
                        FilledButton.icon(
                          onPressed: prediction.unknown ? null : _speak,
                          icon: const Icon(Icons.volume_up),
                          label: const Text('Speak'),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: _controller.cycleConfidenceThreshold,
                          child: Text('Threshold ${(_controller.confidenceThreshold * 100).toStringAsFixed(0)}%'),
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
    required this.frameSize,
    required this.rotationDegrees,
    required this.mirror,
  });

  final List<NormalizedLandmark> landmarks;
  final Size frameSize;
  final int rotationDegrees;
  final bool mirror;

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
    final transform = PreviewTransform.fit(
      frameSize: frameSize,
      rotationDegrees: rotationDegrees,
      viewSize: size,
      mirror: mirror,
    );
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
      old.landmarks != landmarks || old.rotationDegrees != rotationDegrees || old.frameSize != frameSize;
}
