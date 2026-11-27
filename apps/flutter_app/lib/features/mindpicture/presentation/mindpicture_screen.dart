import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/object_detection.dart';
import 'mindpicture_controller.dart';

class MindPictureScreen extends ConsumerStatefulWidget {
  const MindPictureScreen({super.key, this.controller});

  final MindPictureController? controller;

  @override
  ConsumerState<MindPictureScreen> createState() => _MindPictureScreenState();
}

class _MindPictureScreenState extends ConsumerState<MindPictureScreen> {
  late final MindPictureController _controller;
  late final bool _ownsController;
  final _tts = FlutterTts();

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? MindPictureController();
    _ownsController = widget.controller == null;
    _controller.addListener(_changed);
    if (_controller.status == MindPictureStatus.idle) {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (_ownsController) _controller.dispose();
    try {
      _tts.stop();
    } catch (_) {
      // Ignore TTS cleanup failures on unsupported platforms/tests.
    }
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _speak() async {
    try {
      final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
      await _tts.setSpeechRate(rate);
      await _tts.speak(_controller.voiceDescription());
    } catch (_) {
      // Ignore TTS plugin errors so UI interaction remains resilient.
    }
  }

  Future<void> _saveToVisualMemory(DetectedObject obj) async {
    await saveConfirmedObservation(
      ref,
      objectName: obj.label,
      relativePosition: obj.horizontalPosition(_controller.imageWidth),
      confidence: obj.score,
      sourceModule: 'mindpicture',
      category: 'Vision',
      provenance: 'user_confirmed',
      modelVersion: 'efficientdet-lite0-fp32-v1',
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saved "${obj.label}" to VisualMemory.'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;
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
                  Icon(Icons.visibility_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(child: Text('MindPicture', style: theme.textTheme.headlineMedium)),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Experimental — camera objects only', tone: StatusTone.info),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Captures an image and detects supported objects on this device. '
                'It does not estimate distance or warn about obstacles.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppTokens.spaceL),
              _content(theme, status),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(ThemeData theme, MindPictureStatus status) {
    if (status == MindPictureStatus.error && _controller.errorCode == 'permission') {
      return PermissionState(
        title: 'Camera permission needed',
        message: _controller.errorMessage ??
            'MindPicture needs camera access to capture and analyse images.',
        onRequest: _controller.initialize,
        onOpenSettings: openAppSettings,
      );
    }
    if (status == MindPictureStatus.error) {
      return Column(
        children: [
          ErrorState(
            message: _controller.errorMessage ?? 'Camera analysis failed.',
            onRetry: _controller.retryLastFailedAction,
          ),
          if (_controller.lastFailedAction == MindPictureAction.capture ||
              _controller.lastFailedAction == MindPictureAction.analyzeFile) ...[
            const SizedBox(height: AppTokens.spaceM),
            SecondaryAction(
              label: 'Back to camera',
              icon: Icons.camera_alt_outlined,
              onPressed: _controller.clear,
            ),
          ],
        ],
      );
    }
    if (status == MindPictureStatus.initializing) {
      return const LoadingState(message: 'Preparing camera and object detector…');
    }

    final isAnalyzing = status == MindPictureStatus.analyzing;
    final frameWidget = _controller.imagePath != null
        ? _capturedImageBox(theme)
        : _previewBox(theme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
          child: Stack(
            alignment: Alignment.center,
            children: [
              frameWidget,
              if (isAnalyzing)
                Positioned(
                  top: AppTokens.spaceM,
                  left: AppTokens.spaceM,
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceM,
                        vertical: AppTokens.spaceS,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: AppTokens.spaceS),
                          Text(
                            'Analysing image...',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (isAnalyzing) ...[
          const SizedBox(height: AppTokens.spaceS),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: AppTokens.spaceL),
        Wrap(
          spacing: AppTokens.spaceS,
          runSpacing: AppTokens.spaceS,
          children: [
            if (status == MindPictureStatus.idle)
              PrimaryAction(
                label: 'Resume camera',
                icon: Icons.play_arrow,
                onPressed: _controller.initialize,
              )
            else
              PrimaryAction(
                label: 'Capture and analyse',
                icon: Icons.camera_alt,
                onPressed: status == MindPictureStatus.ready || status == MindPictureStatus.result
                    ? _controller.captureAndAnalyze
                    : null,
              ),
            if (_controller.hasCaptured)
              SecondaryAction(
                label: 'Read result aloud',
                icon: Icons.volume_up,
                onPressed: _speak,
              ),
            if (_controller.hasCaptured)
              SecondaryAction(
                label: 'Clear',
                icon: Icons.clear,
                onPressed: _controller.clear,
              ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceL),
        _results(theme, status),
      ],
    );
  }

  Widget _capturedImageBox(ThemeData theme) {
    final width = _controller.imageWidth;
    final height = _controller.imageHeight;
    final aspectRatio = (width > 0 && height > 0) ? (width / height) : (4 / 3);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.file(
                File(_controller.imagePath!),
                fit: BoxFit.fill,
                errorBuilder: (_, __, ___) => Container(
                  color: theme.colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Text(
                    'Captured image preview',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
              if (_controller.detections.isNotEmpty)
                CustomPaint(
                  key: const ValueKey('mindpicture_detection_overlay'),
                  painter: _DetectionOverlayPainter(
                    detections: _controller.detections,
                    imageWidth: width,
                    imageHeight: height,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _previewBox(ThemeData theme) {
    final preview = _controller.previewController;
    if (preview is CameraController && preview.value.isInitialized) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: CameraPreview(preview),
        ),
      );
    }
    return Container(
      height: 280,
      color: theme.colorScheme.surface,
      child: Center(
        child: Text(
          _controller.status == MindPictureStatus.idle
              ? 'Camera paused'
              : 'Camera preview unavailable',
          style: theme.textTheme.bodyMedium,
        ),
      ),
    );
  }

  Widget _results(ThemeData theme, MindPictureStatus status) {
    if (status == MindPictureStatus.analyzing) {
      return AppCard(
        child: Text(
          'Detection results will appear here once analysis completes.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }
    if (_controller.hasCaptured && _controller.detections.isEmpty) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('No supported objects detected', style: theme.textTheme.titleLarge),
            const SizedBox(height: AppTokens.spaceS),
            Semantics(
              liveRegion: true,
              child: Text(
                _controller.sceneSummary(),
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Try capturing again with clearer lighting or a different angle.',
              style: theme.textTheme.bodyMedium,
            ),
            const Divider(),
            Text(
              'This detector identifies supported object categories only. It does '
              'not estimate distance, safety alerts or obstacle proximity.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }
    if (!_controller.hasCaptured) {
      return AppCard(
        child: Text(
          status == MindPictureStatus.idle
              ? 'Camera is paused. Resume the camera to capture an image.'
              : 'No detection results yet. Capture an image to see supported objects.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }
    final summary = _controller.sceneSummary();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Detected objects', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(AppTokens.spaceM),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(AppTokens.radiusControl),
              ),
              child: Text(
                summary,
                key: const ValueKey('mindpicture_scene_summary'),
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          for (final object in _controller.detections)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceS),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('${object.label} (${object.score.toStringAsFixed(2)})')),
                      Text(
                        object.horizontalPosition(_controller.imageWidth),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTokens.spaceXS),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => _saveToVisualMemory(object),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('Save to VisualMemory'),
                    ),
                  ),
                ],
              ),
            ),
          const Divider(),
          Text(
            'Position labels are approximate locations inside the image, derived '
            'from the detection box. They are NOT distances, safety alerts or '
            'obstacle proximity.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _DetectionOverlayPainter extends CustomPainter {
  const _DetectionOverlayPainter({
    required this.detections,
    required this.imageWidth,
    required this.imageHeight,
  });

  final List<DetectedObject> detections;
  final int imageWidth;
  final int imageHeight;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageWidth <= 0 || imageHeight <= 0 || size.isEmpty) return;
    final scaleX = size.width / imageWidth;
    final scaleY = size.height / imageHeight;

    final boxPaint = Paint()
      ..color = const Color(0xFF34D399)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    final badgePaint = Paint()..color = const Color(0xCC111827);

    for (final det in detections) {
      final rect = Rect.fromLTRB(
        (det.left * scaleX).clamp(0.0, size.width),
        (det.top * scaleY).clamp(0.0, size.height),
        (det.right * scaleX).clamp(0.0, size.width),
        (det.bottom * scaleY).clamp(0.0, size.height),
      );
      canvas.drawRect(rect, boxPaint);

      final label = '${det.label} ${(det.score * 100).toStringAsFixed(0)}%';
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: size.width);

      const padH = 6.0;
      const padV = 3.0;
      final badgeWidth = painter.width + padH * 2;
      final badgeHeight = painter.height + padV * 2;
      final badgeTop = (rect.top - badgeHeight) >= 0 ? rect.top - badgeHeight : rect.top;
      final badgeLeft = rect.left.clamp(0.0, (size.width - badgeWidth).clamp(0.0, size.width));
      final badgeRect = Rect.fromLTWH(badgeLeft, badgeTop, badgeWidth, badgeHeight);

      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(4)),
        badgePaint,
      );
      painter.paint(canvas, Offset(badgeLeft + padH, badgeTop + padV));
    }
  }

  @override
  bool shouldRepaint(_DetectionOverlayPainter old) =>
      old.detections != detections ||
      old.imageWidth != imageWidth ||
      old.imageHeight != imageHeight;
}
