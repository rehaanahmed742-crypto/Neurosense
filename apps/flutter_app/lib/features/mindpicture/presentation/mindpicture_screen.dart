import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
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
    _controller.initialize();
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (_ownsController) _controller.dispose();
    _tts.stop();
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _speak() async {
    final rate = ref.read(settingsProvider).value?.speechRate ?? 1.0;
    await _tts.setSpeechRate(rate);
    await _tts.speak(_controller.voiceDescription());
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
    if (status == MindPictureStatus.error) {
      return ErrorState(
        message: _controller.errorMessage ?? 'Camera analysis failed.',
        onRetry: _controller.initialize,
      );
    }
    if (status == MindPictureStatus.initializing) {
      return const LoadingState(message: 'Preparing camera and object detector…');
    }
    if (status == MindPictureStatus.analyzing) {
      return const LoadingState(message: 'Analysing the captured image…');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
          child: _controller.imagePath != null
              ? Image.file(
                  File(_controller.imagePath!),
                  height: 280,
                  fit: BoxFit.cover,
                )
              : _previewBox(theme),
        ),
        const SizedBox(height: AppTokens.spaceL),
        Wrap(
          spacing: AppTokens.spaceS,
          children: [
            PrimaryAction(
              label: 'Capture and analyse',
              icon: Icons.camera_alt,
              onPressed: status == MindPictureStatus.ready || status == MindPictureStatus.result
                  ? _controller.captureAndAnalyze
                  : null,
            ),
            if (_controller.hasResult)
              SecondaryAction(
                label: 'Read result aloud',
                icon: Icons.volume_up,
                onPressed: _speak,
              ),
            if (_controller.hasResult)
              SecondaryAction(
                label: 'Clear',
                icon: Icons.clear,
                onPressed: _controller.clear,
              ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceL),
        _results(theme),
      ],
    );
  }

  Widget _previewBox(ThemeData theme) {
    final preview = _controller.previewController;
    if (preview is CameraController && preview.value.isInitialized) {
      return AspectRatio(
        aspectRatio: preview.value.aspectRatio,
        child: CameraPreview(preview),
      );
    }
    return Container(
      height: 280,
      color: theme.colorScheme.surface,
      child: Center(
        child: Text(
          'Camera preview unavailable',
          style: theme.textTheme.bodyMedium,
        ),
      ),
    );
  }

  Widget _results(ThemeData theme) {
    if (!_controller.hasResult) {
      return AppCard(
        child: Text(
          'No detection results yet. Capture an image to see supported objects.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Detected objects', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          for (final object in _controller.detections)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXS),
              child: Row(
                children: [
                  Expanded(child: Text('${object.label} (${object.score.toStringAsFixed(2)})')),
                  Text(
                    object.horizontalPosition(_controller.imageWidth),
                    style: theme.textTheme.bodySmall,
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
