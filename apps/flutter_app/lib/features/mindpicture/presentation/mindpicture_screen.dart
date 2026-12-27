import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/voice_feedback.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/object_detection.dart';
import '../data/ocr_text_service.dart';
import '../data/open_vocab_vision.dart';
import '../domain/visual_assist_analyzers.dart';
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
  final TextEditingController _findController = TextEditingController();
  bool _showFindInput = false;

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
    _findController.dispose();
    _controller.removeListener(_changed);
    if (_ownsController) _controller.dispose();
    AppVoice.stop();
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  double _currentSpeechRate() {
    try {
      return ref.read(settingsProvider).value?.speechRate ?? 1.0;
    } catch (_) {
      // Allow reading aloud even when mounted without a ProviderScope in tests.
      return 1.0;
    }
  }

  Future<void> _speak() async {
    await AppVoice.speakNow(
      _controller.voiceDescription(),
      rate: _currentSpeechRate(),
    );
  }

  Future<void> _speakOcrText(TextOcrResult ocr) async {
    await AppVoice.speakNow(
      _controller.ocrSpeechText(ocr),
      rate: _currentSpeechRate(),
    );
  }

  Future<void> _speakLightAndColor() async {
    await AppVoice.speakNow(
      _controller.lightAndColorSummary(),
      rate: _currentSpeechRate(),
    );
  }

  Future<void> _submitFindTarget(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      await _clearFindTarget();
      return;
    }
    _findController.text = trimmed;
    setState(() => _showFindInput = false);
    await _controller.setFindTarget(trimmed);
  }

  Future<void> _clearFindTarget() async {
    _findController.clear();
    setState(() => _showFindInput = false);
    await _controller.setFindTarget(null);
  }

  Future<void> _copyOcrText(TextOcrResult ocr) async {
    await Clipboard.setData(ClipboardData(text: ocr.text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Copied text to clipboard.'),
        ),
      );
  }

  Future<void> _saveOcrTextToVisualMemory(TextOcrResult ocr) async {
    final snippet = ocr.cleanSpeechText;
    if (snippet.isEmpty) return;
    final objectName =
        snippet.length > 80 ? '${snippet.substring(0, 77)}...' : snippet;
    await saveConfirmedObservation(
      ref,
      objectName: objectName,
      relativePosition: 'printed text in view',
      confidence: 0.95,
      sourceModule: 'mindpicture',
      category: 'Text / OCR',
      provenance: 'user_confirmed',
      note: ocr.text,
      modelVersion: 'mlkit-text-recognition-v2',
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Saved text to VisualMemory.'),
        ),
      );
  }

  Future<void> _saveToVisualMemory(
    DetectedObject obj, {
    String? relativePositionOverride,
    String modelVersion = 'efficientdet-lite0-fp32-v1',
  }) async {
    await saveConfirmedObservation(
      ref,
      objectName: obj.label,
      relativePosition:
          relativePositionOverride ?? obj.horizontalPosition(_controller.imageWidth),
      confidence: obj.score,
      sourceModule: 'mindpicture',
      category: 'Vision',
      provenance: 'user_confirmed',
      modelVersion: modelVersion,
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

  Future<void> _showTeachDialog() async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) => const _TeachItemDialog(),
    );
    if (label == null || label.trim().isEmpty || !mounted) return;

    final saved = await _controller.teachCurrentObject(label);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            saved
                ? 'Learned "${label.trim()}" for offline recognition.'
                : 'Point the camera at the item first so an embedding is ready.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _controller.status;

    ref.listen<String?>(pendingVisionAssistModeProvider, (previous, next) {
      if (next == null || next == previous) return;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _controller.initialize();
        final mode = next == 'readBookText'
            ? VisionAssistMode.readBookText
            : VisionAssistMode.everything;
        _controller.setAssistMode(mode);
        await AppVoice.speakNow(
          mode == VisionAssistMode.readBookText
              ? 'Book reader open. Point the camera at a page.'
              : 'Vision open. Describing your surroundings.',
        );
        if (mounted) {
          ref.read(pendingVisionAssistModeProvider.notifier).state = null;
        }
      });
    });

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
              Wrap(
                spacing: AppTokens.spaceM,
                runSpacing: AppTokens.spaceXS,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.visibility_outlined,
                          size: 28, color: theme.colorScheme.primary),
                      const SizedBox(width: AppTokens.spaceS),
                      Flexible(
                        child: Text(
                          'MindPicture',
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                    ],
                  ),
                  const StatusPill(
                    label: 'Experimental — camera objects only',
                    tone: StatusTone.info,
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              Text(
                'Captures or continuously scans live camera surroundings, open-vocabulary '
                'objects, and printed book/document text offline. '
                'It does not estimate distance or warn about obstacles.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: AppTokens.spaceS),
              SegmentedButton<VisionAssistMode>(
                key: const ValueKey('mindpicture_assist_mode'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: const [
                  ButtonSegment<VisionAssistMode>(
                    value: VisionAssistMode.everything,
                    icon: Icon(Icons.auto_awesome_outlined, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Everything'),
                    ),
                  ),
                  ButtonSegment<VisionAssistMode>(
                    value: VisionAssistMode.readBookText,
                    icon: Icon(Icons.menu_book_outlined, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Read book / text'),
                    ),
                  ),
                  ButtonSegment<VisionAssistMode>(
                    value: VisionAssistMode.objectsOnly,
                    icon: Icon(Icons.category_outlined, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Objects'),
                    ),
                  ),
                ],
                selected: <VisionAssistMode>{_controller.assistMode},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    _controller.setAssistMode(selection.first);
                  }
                },
              ),
              const SizedBox(height: AppTokens.spaceM),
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
      return const LoadingState(
          message: 'Preparing camera and object detector…');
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
              if (_controller.imagePath == null && _controller.supportsLiveStream)
                Positioned(
                  top: AppTokens.spaceS,
                  left: AppTokens.spaceS,
                  child: StatusPill(
                    label: _controller.isLiveStreaming
                        ? (_controller.isFrontCamera ? 'Live · Front' : 'Live · Back')
                        : 'Paused',
                    tone: _controller.isLiveStreaming
                        ? StatusTone.success
                        : StatusTone.neutral,
                    icon: _controller.isLiveStreaming
                        ? Icons.sensors
                        : Icons.pause_circle_outline,
                  ),
                ),
              if (_controller.imagePath == null && _controller.canSwitchCamera)
                Positioned(
                  top: AppTokens.spaceS,
                  right: AppTokens.spaceS,
                  child: IconAction(
                    key: const ValueKey('mindpicture_switch_camera'),
                    icon: Icons.cameraswitch_outlined,
                    label: 'Switch camera',
                    color: Colors.white,
                    backgroundColor: Colors.black.withValues(alpha: 0.56),
                    onPressed: isAnalyzing ? null : _controller.switchCamera,
                  ),
                ),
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
                onPressed: status == MindPictureStatus.ready ||
                        status == MindPictureStatus.result
                    ? _controller.captureAndAnalyze
                    : null,
              ),
            if (_controller.supportsLiveStream && status != MindPictureStatus.idle)
              SecondaryAction(
                label: _controller.isLiveStreaming ? 'Pause live' : 'Resume live',
                icon: _controller.isLiveStreaming
                    ? Icons.pause_outlined
                    : Icons.play_arrow_outlined,
                onPressed: isAnalyzing ? null : _controller.toggleLiveStream,
              ),
            if (_controller.hasCaptured ||
                _controller.hasResult ||
                _controller.hasReadableText)
              SecondaryAction(
                label: 'Read result aloud',
                icon: Icons.volume_up,
                onPressed: _speak,
              ),
            if (_controller.supportsLiveStream || _controller.canTeachCurrentObject)
              SecondaryAction(
                label: 'Teach this item',
                icon: Icons.add_circle_outline,
                onPressed:
                    _controller.canTeachCurrentObject ? _showTeachDialog : null,
              ),
            if (_controller.hasCaptured)
              SecondaryAction(
                label: 'Clear',
                icon: Icons.clear,
                onPressed: _controller.clear,
              ),
          ],
        ),
        if (_controller.supportsLiveStream) ...[
          const SizedBox(height: AppTokens.spaceS),
          AppCard(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto-speak live surroundings'),
              subtitle: const Text(
                'Speaks newly detected objects and text aloud with a 3.5 second cooldown',
              ),
              value: _controller.autoSpeakEnabled,
              onChanged: _controller.setAutoSpeak,
            ),
          ),
        ],
        if (_controller.latestCrosswalk?.hasSignal ?? false) ...[
          const SizedBox(height: AppTokens.spaceM),
          _crosswalkBanner(theme, _controller.latestCrosswalk!),
        ],
        if (_controller.latestLightAndColor != null) ...[
          const SizedBox(height: AppTokens.spaceM),
          _lightAndColorCard(theme, _controller.latestLightAndColor!),
        ],
        if (status == MindPictureStatus.ready ||
            status == MindPictureStatus.result) ...[
          const SizedBox(height: AppTokens.spaceM),
          _findMyItemCard(theme),
        ],
        if (!isAnalyzing &&
            _controller.assistMode != VisionAssistMode.objectsOnly &&
            (_controller.latestOcr?.hasReadableText ?? false)) ...[
          const SizedBox(height: AppTokens.spaceL),
          _bookTextCard(theme, _controller.latestOcr!),
        ],
        const SizedBox(height: AppTokens.spaceL),
        _results(theme, status),
        if (_controller.personalObjects.isNotEmpty) ...[
          const SizedBox(height: AppTokens.spaceL),
          _personalObjectsCard(theme),
        ],
      ],
    );
  }

  Widget _capturedImageBox(ThemeData theme) {
    final width = _controller.imageWidth;
    final height = _controller.imageHeight;
    final aspectRatio = (width > 0 && height > 0) ? (width / height) : (4 / 3);
    final boxed = _controller.boxedDetections;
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
              if (boxed.isNotEmpty)
                CustomPaint(
                  key: const ValueKey('mindpicture_detection_overlay'),
                  painter: _DetectionOverlayPainter(
                    detections: boxed,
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
    final boxed = _controller.boxedDetections;
    final width = _controller.imageWidth;
    final height = _controller.imageHeight;
    if (preview is CameraController && preview.value.isInitialized) {
      final aspectRatio =
          (width > 0 && height > 0) ? (width / height) : (4 / 3);
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(child: CameraPreview(preview)),
                if (boxed.isNotEmpty)
                  CustomPaint(
                    key: const ValueKey('mindpicture_detection_overlay'),
                    painter: _DetectionOverlayPainter(
                      detections: boxed,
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
    return Container(
      height: 280,
      width: double.infinity,
      color: theme.colorScheme.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(AppTokens.spaceL),
              child: Text(
                _controller.status == MindPictureStatus.idle
                    ? 'Camera paused'
                    : _controller.isLiveStreaming
                        ? 'Live scan active'
                        : 'Camera preview unavailable',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          if (boxed.isNotEmpty)
            CustomPaint(
              key: const ValueKey('mindpicture_detection_overlay'),
              painter: _DetectionOverlayPainter(
                detections: boxed,
                imageWidth: width,
                imageHeight: height,
              ),
            ),
        ],
      ),
    );
  }

  Widget _findMyItemCard(ThemeData theme) {
    final target = _controller.findTargetLabel;
    final spotted = _controller.findTargetSpottedNow;
    final cue = _controller.findTargetDirectionCue;
    final lastSeen = _controller.findTargetLastSeenNote;
    final personalItems = _controller.personalObjects;

    return AppCard(
      key: const ValueKey('mindpicture_find_item_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceXS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.search_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              Text('Ask or find anything', style: theme.textTheme.titleMedium),
              if (target != null)
                StatusPill(
                  label: spotted ? 'Spotted' : 'Searching: $target',
                  tone: spotted ? StatusTone.success : StatusTone.info,
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXS),
          Text(
            'Type what you want to identify (e.g. chair, bottle, person, keys). '
            'You can also type "describe everything" to hear all visible objects.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppTokens.spaceS),
          TextField(
            key: const ValueKey('mindpicture_find_input'),
            controller: _findController,
            textInputAction: TextInputAction.search,
            onSubmitted: _submitFindTarget,
            decoration: InputDecoration(
              labelText: 'What should I identify?',
              hintText: 'e.g. chair, bottle, phone, person, keys',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: 'Identify / find',
                icon: const Icon(Icons.search),
                onPressed: () => _submitFindTarget(_findController.text),
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceS),
          Wrap(
            spacing: AppTokens.spaceXS,
            runSpacing: AppTokens.spaceXS,
            children: [
              ActionChip(
                key: const ValueKey('mindpicture_describe_all'),
                avatar: const Icon(Icons.record_voice_over_outlined, size: 16),
                label: const Text('Describe everything'),
                onPressed: () async {
                  await AppVoice.speakNow(_controller.voiceDescription(),
                      rate: _currentSpeechRate());
                },
              ),
              for (final item in personalItems)
                ChoiceChip(
                  label: Text(item.label),
                  selected: target != null &&
                      target.toLowerCase() == item.label.trim().toLowerCase(),
                  onSelected: (selected) {
                    if (selected) {
                      _submitFindTarget(item.label);
                    } else {
                      _clearFindTarget();
                    }
                  },
                ),
              if (target != null)
                ActionChip(
                  key: const ValueKey('mindpicture_find_clear'),
                  avatar: const Icon(Icons.close, size: 16),
                  label: const Text('Clear target'),
                  onPressed: _clearFindTarget,
                ),
            ],
          ),
          if (target != null && (spotted || lastSeen != null)) ...[
            const SizedBox(height: AppTokens.spaceS),
            Semantics(
              liveRegion: true,
              child: Container(
                key: const ValueKey('mindpicture_find_status'),
                padding: const EdgeInsets.all(AppTokens.spaceM),
                decoration: BoxDecoration(
                  color: spotted
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppTokens.radiusControl),
                  border: Border.all(
                    color: spotted
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                  ),
                ),
                child: Text(
                  spotted
                      ? (cue ?? '$target spotted in view')
                      : (lastSeen ?? 'Searching for $target...'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: spotted
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onSurface,
                    fontWeight: spotted ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _lightAndColorCard(ThemeData theme, LightAndColorResult light) {
    final isDarkWarning = light.lightCondition == LightCondition.veryDark;
    return AppCard(
      key: const ValueKey('mindpicture_light_color_card'),
      child: Wrap(
        spacing: AppTokens.spaceS,
        runSpacing: AppTokens.spaceS,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          StatusPill(
            label: '${light.colorName} · ${light.lightCue}',
            tone: isDarkWarning ? StatusTone.warning : StatusTone.info,
            icon: Icons.wb_sunny_outlined,
          ),
          SecondaryAction(
            label: 'Check Light & Color',
            icon: Icons.record_voice_over_outlined,
            onPressed: _speakLightAndColor,
          ),
        ],
      ),
    );
  }

  Widget _crosswalkBanner(ThemeData theme, TrafficSignalAdvisory advisory) {
    final tone = switch (advisory.state) {
      CrosswalkSignalState.stopRed => StatusTone.error,
      CrosswalkSignalState.walkGreen => StatusTone.success,
      CrosswalkSignalState.cautionYellow => StatusTone.warning,
      CrosswalkSignalState.none => StatusTone.info,
    };
    return Semantics(
      liveRegion: true,
      child: AppCard(
        key: const ValueKey('mindpicture_crosswalk_banner'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: AppTokens.spaceS,
              runSpacing: AppTokens.spaceXS,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.traffic_outlined,
                  size: 20,
                  color: theme.colorScheme.error,
                ),
                Text(
                  'Crosswalk Cue (Advisory Only)',
                  style: theme.textTheme.titleMedium,
                ),
                StatusPill(label: advisory.label, tone: tone),
              ],
            ),
            const SizedBox(height: AppTokens.spaceS),
            Text(
              advisory.advisoryDisclaimer,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bookTextCard(ThemeData theme, TextOcrResult ocr) {
    final highlights = _controller.latestOcrHighlights;
    final hasHighlights = highlights != null && highlights.hasHighlights;

    return AppCard(
      key: const ValueKey('mindpicture_book_text_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceXS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 22,
                color: theme.colorScheme.primary,
              ),
              Text('Book / Document Text', style: theme.textTheme.titleLarge),
              const StatusPill(
                label: 'Offline OCR',
                tone: StatusTone.success,
              ),
            ],
          ),
          if (hasHighlights) ...[
            const SizedBox(height: AppTokens.spaceM),
            Container(
              key: const ValueKey('mindpicture_ocr_highlights'),
              padding: const EdgeInsets.all(AppTokens.spaceM),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(AppTokens.radiusControl),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Important Highlights',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppTokens.spaceXS),
                  Wrap(
                    spacing: AppTokens.spaceXS,
                    runSpacing: AppTokens.spaceXS,
                    children: [
                      for (final note in highlights.banknoteHints)
                        StatusPill(
                          label: 'Banknote: $note',
                          tone: StatusTone.success,
                          icon: Icons.payments_outlined,
                        ),
                      for (final exp in highlights.expiryDates)
                        StatusPill(
                          label: 'Expiry: $exp',
                          tone: StatusTone.warning,
                          icon: Icons.event_busy_outlined,
                        ),
                      for (final dose in highlights.dosages)
                        StatusPill(
                          label: 'Dosage: $dose',
                          tone: StatusTone.info,
                          icon: Icons.medication_outlined,
                        ),
                      for (final price in highlights.pricesAndAmounts)
                        StatusPill(
                          label: 'Price: $price',
                          tone: StatusTone.info,
                          icon: Icons.sell_outlined,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          Container(
            padding: const EdgeInsets.all(AppTokens.spaceM),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppTokens.radiusControl),
              border: Border.all(
                color: theme.colorScheme.outlineVariant,
              ),
            ),
            child: SelectableText(
              ocr.text,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurface,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              PrimaryAction(
                label: 'Read text aloud',
                icon: Icons.volume_up,
                onPressed: () => _speakOcrText(ocr),
              ),
              SecondaryAction(
                label: 'Copy text',
                icon: Icons.copy_outlined,
                onPressed: () => _copyOcrText(ocr),
              ),
              SecondaryAction(
                label: 'Save text to VisualMemory',
                icon: Icons.bookmark_add_outlined,
                onPressed: () => _saveOcrTextToVisualMemory(ocr),
              ),
            ],
          ),
        ],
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
    if (_controller.hasCaptured &&
        _controller.detections.isEmpty &&
        !(_controller.hasReadableText &&
            _controller.assistMode != VisionAssistMode.objectsOnly)) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('No supported objects detected',
                style: theme.textTheme.titleLarge),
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

    if (!_controller.hasCaptured && !_controller.isLiveStreaming) {
      return AppCard(
        child: Text(
          status == MindPictureStatus.idle
              ? 'Camera is paused. Resume the camera to capture an image.'
              : 'No detection results yet. Capture an image to see supported objects.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }

    final isLiveView = !_controller.hasCaptured && _controller.isLiveStreaming;
    final hasAnyText = _controller.hasReadableText &&
        _controller.assistMode != VisionAssistMode.objectsOnly;
    final summary =
        (_controller.detections.isEmpty && !hasAnyText && isLiveView)
            ? (_controller.assistMode == VisionAssistMode.readBookText
                ? 'Scanning for printed text… point the camera at a book or label.'
                : 'Scanning surroundings… point the camera at an object or text.')
            : _controller.sceneSummary();
    final boxedSet = _controller.boxedDetections;
    final ovMatches = _controller.openVocabMatches;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceXS,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isLiveView ? 'Live surroundings' : 'Detected objects',
                style: theme.textTheme.titleLarge,
              ),
              if (isLiveView)
                const StatusPill(
                  label: 'Live scan',
                  tone: StatusTone.info,
                  icon: Icons.radar,
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(AppTokens.spaceM),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(AppTokens.radiusControl),
              ),
              child: Text(
                summary,
                key: const ValueKey('mindpicture_scene_summary'),
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
          if (ovMatches.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceM),
            Wrap(
              spacing: AppTokens.spaceXS,
              runSpacing: AppTokens.spaceXS,
              children: [
                for (final match in ovMatches)
                  StatusPill(
                    label: match.isPersonal
                        ? '${match.label} · Personal ${(match.confidence * 100).toStringAsFixed(0)}%'
                        : '${match.label} · ${(match.confidence * 100).toStringAsFixed(0)}%',
                    tone: match.isPersonal ? StatusTone.success : StatusTone.info,
                    icon: match.isPersonal
                        ? Icons.star_outline
                        : Icons.auto_awesome_outlined,
                  ),
              ],
            ),
          ],
          if (_controller.detections.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceM),
            for (final object in _controller.detections)
              _detectionRow(
                theme,
                object,
                isBoxed: boxedSet.any((b) => identical(b, object)),
                openVocabMatch: _findOpenVocabMatch(ovMatches, object.label),
              ),
          ],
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

  OpenVocabMatch? _findOpenVocabMatch(
    List<OpenVocabMatch> matches,
    String label,
  ) {
    final norm = label.trim().toLowerCase();
    for (final m in matches) {
      if (m.label.trim().toLowerCase() == norm) return m;
    }
    return null;
  }

  Widget _detectionRow(
    ThemeData theme,
    DetectedObject object, {
    required bool isBoxed,
    required OpenVocabMatch? openVocabMatch,
  }) {
    final positionText = isBoxed
        ? object.horizontalPosition(_controller.imageWidth)
        : (openVocabMatch?.isPersonal ?? false)
            ? 'personal item in view'
            : 'open-vocab match in view';
    final modelVersion = isBoxed
        ? 'efficientdet-lite0-fp32-v1'
        : 'mobileclip-s2-open-vocab-v1';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceS),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${object.label} (${object.score.toStringAsFixed(2)})'),
              ),
              const SizedBox(width: AppTokens.spaceS),
              Flexible(
                child: Text(
                  positionText,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXS),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () => _saveToVisualMemory(
                object,
                relativePositionOverride: isBoxed ? null : positionText,
                modelVersion: modelVersion,
              ),
              icon: const Icon(Icons.bookmark_add_outlined, size: 18),
              label: const Text('Save to VisualMemory'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _personalObjectsCard(ThemeData theme) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Taught personal items', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceS),
          for (final item in _controller.personalObjects)
            Row(
              children: [
                const Icon(Icons.star_outline, size: 18),
                const SizedBox(width: AppTokens.spaceS),
                Expanded(child: Text(item.label)),
                IconAction(
                  icon: Icons.delete_outline,
                  label: 'Remove ${item.label}',
                  onPressed: () => _controller.removePersonalObject(item.id),
                ),
              ],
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
      final badgeTop =
          (rect.top - badgeHeight) >= 0 ? rect.top - badgeHeight : rect.top;
      final badgeLeft =
          rect.left.clamp(0.0, (size.width - badgeWidth).clamp(0.0, size.width));
      final badgeRect =
          Rect.fromLTWH(badgeLeft, badgeTop, badgeWidth, badgeHeight);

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

class _TeachItemDialog extends StatefulWidget {
  const _TeachItemDialog();

  @override
  State<_TeachItemDialog> createState() => _TeachItemDialogState();
}

class _TeachItemDialogState extends State<_TeachItemDialog> {
  final TextEditingController _textController = TextEditingController();

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Teach this item'),
      content: TextField(
        controller: _textController,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Item name',
          hintText: 'e.g. My House Keys, Blue Goggles',
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_textController.text),
          child: const Text('Save item'),
        ),
      ],
    );
  }
}
