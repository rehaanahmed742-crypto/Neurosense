import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/accessibility/voice_feedback.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/confidence_meter.dart';
import '../../../shared/widgets/status_pill.dart';
import '../../biosense/data/biosense_vision_service.dart';
import '../../biosense/domain/biosense_entity.dart';
import '../../biosense/domain/detection_filter.dart';
import '../../mindpicture/data/object_detection.dart';
import '../data/farm_detector.dart';
import '../data/farm_providers.dart';
import '../data/farm_scan_repository.dart';
import '../domain/farm_models.dart';

class FarmCountScreen extends ConsumerStatefulWidget {
  const FarmCountScreen({super.key});

  @override
  ConsumerState<FarmCountScreen> createState() => _FarmCountScreenState();
}

class _FarmCountScreenState extends ConsumerState<FarmCountScreen> {
  final TextEditingController _farmNameController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  CameraBioSenseSession? _session;
  bool _cameraStarting = false;
  String? _cameraError;
  bool _counting = false;
  Timer? _timer;

  FarmCounts _counts = FarmCounts.zero;
  Map<FarmClass, double> _confidences = const {};
  List<FarmDetection> _detections = const [];
  FarmFrameQuality? _quality;
  String? _uncertainReason;
  DateTime? _lastCountAt;
  String? _thumbnailPath;
  bool _keepThumbnail = true;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _farmNameController.text = ref.read(lastUsedFarmNameProvider);
    // Consume any voice action that brought us here.
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeVoiceAction());
  }

  void _consumeVoiceAction() {
    final action = ref.read(pendingFarmVoiceActionProvider);
    if (action == null) return;
    ref.read(pendingFarmVoiceActionProvider.notifier).state = null;
    switch (action) {
      case FarmVoiceAction.countSheep:
      case FarmVoiceAction.countCows:
      case FarmVoiceAction.countHens:
      case FarmVoiceAction.countPeople:
        if (_session == null && _cameraError == null) {
          _startCamera();
        }
        break;
      case _ when action.isAdjustment:
        if (action.farmClass != null) {
          _adjust(action.farmClass!, action.delta);
        }
        break;
      case FarmVoiceAction.saveCount:
        _saveScan();
        break;
      case FarmVoiceAction.showLastCount:
        _speakLastCount();
        break;
      case FarmVoiceAction.exportCsv:
        // no-op on count screen; handled in history
        break;
      default:
        break;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _session?.dispose();
    _farmNameController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _startCamera() async {
    if (_cameraStarting) return;
    setState(() {
      _cameraStarting = true;
      _cameraError = null;
    });
    try {
      final session = await CameraBioSenseSession.createDefault();
      await session.initialize();
      _session = session;
      _timer = Timer.periodic(const Duration(seconds: 3), (_) {
        _captureAndCount();
      });
      // First count immediately.
      unawaited(_captureAndCount());
    } catch (e) {
      _cameraError = 'Camera unavailable: $e';
    } finally {
      if (mounted) setState(() => _cameraStarting = false);
    }
  }

  Future<void> _stopCamera() async {
    _timer?.cancel();
    _timer = null;
    await _session?.dispose();
    _session = null;
    if (mounted) setState(() {});
  }

  Future<void> _captureAndCount() async {
    final session = _session;
    if (session == null || _counting) return;
    setState(() => _counting = true);
    try {
      final path = await session.takePicture();
      await _countFromPath(path, keepPath: false);
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Capture failed: $e');
      }
    } finally {
      if (mounted) setState(() => _counting = false);
    }
  }

  Future<void> _pickPhoto() async {
    try {
      final file = await _picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;
      await _countFromPath(file.path, keepPath: true);
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Photo pick failed: $e');
    }
  }

  Future<void> _countFromPath(String path, {required bool keepPath}) async {
    final detector = ref.read(farmDetectorProvider);
    final quality = await assessFarmFrameQuality(path);
    DetectionResult detection;
    try {
      detection = await detector.detectFile(path);
    } catch (e) {
      if (mounted) {
        setState(() {
          _uncertainReason = 'Model unavailable: $e';
          _statusMessage = 'Detection failed.';
        });
      }
      return;
    }
    final result = countFarmObjects(
      objects: detection.objects
          .map(
            (o) => DetectedObject(
              label: o.label,
              score: o.score,
              left: o.left,
              top: o.top,
              right: o.right,
              bottom: o.bottom,
            ),
          )
          .toList(),
      imageWidth: detection.imageWidth,
      imageHeight: detection.imageHeight,
      quality: quality,
    );
    if (!mounted) return;
    setState(() {
      _counts = result.counts;
      _confidences = result.confidences;
      _detections = result.detections;
      _quality = result.quality;
      _uncertainReason = result.uncertainReason;
      _lastCountAt = result.timestamp;
      _thumbnailPath = keepPath ? path : (path);
      _statusMessage = result.isUncertain
          ? (result.uncertainReason ?? 'Uncertain')
          : 'Counted ${result.counts.total} in this frame.';
    });
    AppFeedback.light();
  }

  void _adjust(FarmClass fc, int delta) {
    setState(() {
      _counts = _counts.adjusted(fc, delta);
      _statusMessage = 'Adjusted ${fc.label}. Verify manually.';
    });
    AppFeedback.selection();
  }

  Future<void> _speakSummary() async {
    final result = FarmCountResult(
      counts: _counts,
      confidences: _confidences,
      detections: _detections,
      timestamp: _lastCountAt ?? DateTime.now(),
      modelVersion: FarmVisualCatalog.detectorModelVersion,
      quality: _quality,
      uncertainReason: _uncertainReason,
    );
    await AppVoice.speakNow(result.spokenSummary);
  }

  Future<void> _speakLastCount() async {
    final repo = ref.read(farmRepositoryProvider);
    final latest = await repo.latest();
    if (latest == null) {
      await AppVoice.speakNow('No saved farm count yet.');
      return;
    }
    await AppVoice.speakNow(
      '${latest.farmName}: ${latest.summaryText}. Verify manually.',
    );
  }

  Future<void> _saveScan() async {
    final farmName = _farmNameController.text.trim();
    if (farmName.isEmpty) {
      setState(() => _statusMessage = 'Enter a farm or shed name first.');
      return;
    }
    final repo = ref.read(farmRepositoryProvider);
    String? thumb;
    if (_keepThumbnail && _thumbnailPath != null) {
      try {
        final src = File(_thumbnailPath!);
        if (await src.exists()) {
          final dir = await getApplicationDocumentsDirectory();
          final thumbsDir = Directory('${dir.path}/farm_thumbs');
          await thumbsDir.create(recursive: true);
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final dest = File('${thumbsDir.path}/scan_$stamp.jpg');
          await src.copy(dest.path);
          thumb = dest.path;
        }
      } catch (_) {
        thumb = null;
      }
    }
    final scan = FarmScan(
      createdAt: DateTime.now(),
      farmName: farmName,
      counts: _counts,
      notes: _notesController.text.trim().isEmpty
          ? null
          : _notesController.text.trim(),
      thumbnailPath: thumb,
      confidences: _confidences,
    );
    await repo.insert(scan);
    ref.read(lastUsedFarmNameProvider.notifier).state = farmName;
    ref.invalidate(farmScansProvider);
    ref.invalidate(farmDashboardProvider);
    setState(() => _statusMessage = 'Saved scan for $farmName.');
    AppFeedback.medium();
    await AppVoice.speakNow('Saved farm count for $farmName. Verify manually.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppTokens.spaceL),
          children: [
            _verifyBanner(tokens),
            const SizedBox(height: AppTokens.spaceL),
            _farmNameCard(theme, tokens),
            const SizedBox(height: AppTokens.spaceL),
            _cameraCard(theme, tokens),
            const SizedBox(height: AppTokens.spaceL),
            _countsCard(theme, tokens),
            const SizedBox(height: AppTokens.spaceL),
            _saveCard(theme, tokens),
            if (_statusMessage != null) ...[
              const SizedBox(height: AppTokens.spaceL),
              Text(
                _statusMessage!,
                style: theme.textTheme.bodyMedium,
                semanticsLabel: _statusMessage,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _verifyBanner(AppColorTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(AppTokens.spaceM),
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        border: Border.all(color: tokens.warning),
      ),
      child: Row(
        children: [
          Icon(Icons.verified_user_outlined, color: tokens.warning),
          const SizedBox(width: AppTokens.spaceS),
          Expanded(
            child: Text(
              'Counts are approximate estimates from the latest frame. '
              'Hens use a bird proxy (no hen class in the bundled model). '
              'Verify manually before acting.',
              style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _farmNameCard(ThemeData theme, AppColorTokens tokens) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Farm / shed', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceS),
          TextField(
            controller: _farmNameController,
            decoration: const InputDecoration(
              labelText: 'Farm or shed name',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          TextField(
            controller: _notesController,
            decoration: const InputDecoration(
              labelText: 'Notes (optional)',
              border: OutlineInputBorder(),
            ),
            maxLines: 2,
          ),
        ],
      ),
    );
  }

  Widget _cameraCard(ThemeData theme, AppColorTokens tokens) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Camera', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceS),
          if (_session != null && _session!.controller != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              child: SizedBox(
                height: 220,
                child: CameraPreview(_session!.controller!),
              ),
            )
          else
            Container(
              height: 120,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tokens.raised,
                borderRadius: BorderRadius.circular(AppTokens.radiusCard),
              ),
              child: Text(
                _cameraError ?? 'Camera not started. Tap Start, or upload a photo.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              PrimaryAction(
                label: _session == null ? 'Start camera' : 'Stop camera',
                icon: _session == null
                    ? Icons.videocam_outlined
                    : Icons.stop_circle_outlined,
                onPressed: _cameraStarting
                    ? null
                    : (_session == null ? _startCamera : _stopCamera),
              ),
              SecondaryAction(
                label: 'Upload photo',
                icon: Icons.photo_library_outlined,
                onPressed: _counting ? null : _pickPhoto,
              ),
              if (_counting)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (_quality != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Frame quality: ${_quality!.isUsable ? 'usable' : (_quality!.reason ?? 'uncertain')}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _countsCard(ThemeData theme, AppColorTokens tokens) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Counts', style: theme.textTheme.titleLarge),
              const Spacer(),
              StatusPill(
                label: _uncertainReason == null ? 'Estimated' : 'Uncertain',
                tone: _uncertainReason == null
                    ? StatusTone.info
                    : StatusTone.warning,
              ),
            ],
          ),
          if (_uncertainReason != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              _uncertainReason!,
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.warning),
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          for (final fc in FarmClass.values) ...[
            _countRow(fc, theme, tokens),
            const SizedBox(height: AppTokens.spaceM),
          ],
          if (_detections.isNotEmpty) ...[
            Text(
              'Position cues: ${_detections.map((d) => '${d.farmClass.singular} ${d.position}').join(', ')}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceS),
          ],
          Text(
            'Counts are from the latest frame only. Not unique individuals over time.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            children: [
              SecondaryAction(
                label: 'Speak summary',
                icon: Icons.volume_up_outlined,
                onPressed: _speakSummary,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _countRow(FarmClass fc, ThemeData theme, AppColorTokens tokens) {
    final count = _counts.of(fc);
    final conf = _confidences[fc] ?? 0.0;
    final proxy = fc == FarmClass.hens;
    return Semantics(
      label: '${fc.label} count $count',
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fc.label + (proxy ? ' (bird proxy)' : ''),
                  style: theme.textTheme.titleMedium,
                ),
                ConfidenceMeter(
                  value: conf.clamp(0.0, 1.0),
                  uncertain: _uncertainReason != null,
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _adjust(fc, -1),
            icon: const Icon(Icons.remove_circle_outline),
            tooltip: 'Decrease ${fc.label}',
          ),
          Text(
            '$count',
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: () => _adjust(fc, 1),
            icon: const Icon(Icons.add_circle_outline),
            tooltip: 'Increase ${fc.label}',
          ),
        ],
      ),
    );
  }

  Widget _saveCard(ThemeData theme, AppColorTokens tokens) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Save scan', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceS),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep photo on this device'),
            value: _keepThumbnail,
            onChanged: (v) => setState(() => _keepThumbnail = v),
          ),
          const SizedBox(height: AppTokens.spaceS),
          PrimaryAction(
            label: 'Save farm count',
            icon: Icons.save_outlined,
            expand: true,
            onPressed: _saveScan,
          ),
        ],
      ),
    );
  }
}
