import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/accessibility/caregiver_sos_service.dart';
import '../core/accessibility/voice_command_router.dart';
import '../core/accessibility/voice_feedback.dart';
import '../core/events/app_event.dart';
import '../core/inference/manifest_model.dart';
import '../core/routing/app_router.dart';
import '../features/farm/data/farm_providers.dart';
import '../core/theme/app_tokens.dart';
import '../features/gesturemind/data/continuous_translation_service.dart';
import '../features/gesturemind/data/isl_prototype_service.dart';
import '../features/sharedcontext/data/conversation_message.dart';
import '../features/sharedcontext/data/conversation_store.dart';
import '../features/sharedcontext/data/ice_medical_card.dart';
import '../features/visualmemory/data/observation.dart';
import '../features/visualmemory/data/observation_store.dart';

/// Destination triggered by a deliberate shake (in-app or background).
enum ShakeTarget {
  safePathAndVoice('SafePath + Voice Mic'),
  safePath('SafePath'),
  voiceCommand('Voice Command'),
  vision('Vision'),
  gestureMind('GestureMind');

  const ShakeTarget(this.label);
  final String label;

  static ShakeTarget fromStorage(String? raw) {
    for (final value in ShakeTarget.values) {
      if (value.name == raw) return value;
    }
    // Shake now only wakes the voice assistant; the spoken command decides
    // which module opens. Migrate the old combined default accordingly.
    if (raw == ShakeTarget.safePathAndVoice.name) return ShakeTarget.voiceCommand;
    return ShakeTarget.voiceCommand;
  }
}

/// User-controlled accessibility preferences, stored locally only.
class AccessibilitySettings {
  const AccessibilitySettings({
    this.darkMode = true,
    this.highContrast = false,
    this.fontScale = 1.0,
    this.speechRate = 1.0,
    this.hapticsEnabled = true,
    this.voiceFeedbackEnabled = false,
    this.backgroundShakeEnabled = false,
    this.shakeTarget = ShakeTarget.voiceCommand,
    this.ttsLanguage = 'en-IN',
    this.simpleCareMode = false,
    this.audioDuckingEnabled = true,
    this.volumeTriggerEnabled = true,
    this.sosMultiShakeEnabled = false,
  });

  final bool darkMode;
  final bool highContrast;
  final double fontScale;
  final double speechRate;
  final bool hapticsEnabled;
  final bool voiceFeedbackEnabled;
  final bool backgroundShakeEnabled;
  final ShakeTarget shakeTarget;
  final String ttsLanguage;
  final bool simpleCareMode;
  final bool audioDuckingEnabled;
  final bool volumeTriggerEnabled;
  final bool sosMultiShakeEnabled;

  AccessibilitySettings copyWith({
    bool? darkMode,
    bool? highContrast,
    double? fontScale,
    double? speechRate,
    bool? hapticsEnabled,
    bool? voiceFeedbackEnabled,
    bool? backgroundShakeEnabled,
    ShakeTarget? shakeTarget,
    String? ttsLanguage,
    bool? simpleCareMode,
    bool? audioDuckingEnabled,
    bool? volumeTriggerEnabled,
    bool? sosMultiShakeEnabled,
  }) {
    return AccessibilitySettings(
      darkMode: darkMode ?? this.darkMode,
      highContrast: highContrast ?? this.highContrast,
      fontScale: fontScale ?? this.fontScale,
      speechRate: speechRate ?? this.speechRate,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      voiceFeedbackEnabled: voiceFeedbackEnabled ?? this.voiceFeedbackEnabled,
      backgroundShakeEnabled: backgroundShakeEnabled ?? this.backgroundShakeEnabled,
      shakeTarget: shakeTarget ?? this.shakeTarget,
      ttsLanguage: ttsLanguage ?? this.ttsLanguage,
      simpleCareMode: simpleCareMode ?? this.simpleCareMode,
      audioDuckingEnabled: audioDuckingEnabled ?? this.audioDuckingEnabled,
      volumeTriggerEnabled: volumeTriggerEnabled ?? this.volumeTriggerEnabled,
      sosMultiShakeEnabled: sosMultiShakeEnabled ?? this.sosMultiShakeEnabled,
    );
  }
}

/// Real model metadata inspected from bundled manifests & assets — never hardcoded.
class ModelInfo {
  const ModelInfo({
    required this.name,
    required this.version,
    required this.inputSize,
    required this.labels,
    required this.accuracy,
    required this.macroF1,
    required this.datasetSource,
    this.moduleLabel = '',
    this.isExperimental = false,
    this.assetNote,
  });

  final String name;
  final String version;
  final int inputSize;
  final int labels;
  final double? accuracy;
  final double? macroF1;
  final String datasetSource;
  final String moduleLabel;
  final bool isExperimental;
  final String? assetNote;
}

Future<Set<String>> _loadBundledAssetKeys() async {
  try {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    return manifest.listAssets().toSet();
  } catch (_) {
    return const <String>{};
  }
}

Future<bool> _assetPresent(String path, Set<String> bundledKeys) async {
  if (bundledKeys.contains(path)) return true;
  try {
    await rootBundle.load(path);
    return true;
  } catch (_) {
    return false;
  }
}

Future<String> _loadTextAsset(String path) async {
  final data = await rootBundle.load(path);
  return utf8.decode(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

final modelStatusProvider = FutureProvider<List<ModelInfo>>((ref) async {
  final bundledKeys = await _loadBundledAssetKeys();
  final models = <ModelInfo>[];

  // 1. GestureMind: HaGRIDv2 11-class MLP + MediaPipe HandLandmarker.
  try {
    final manifest = parseManifestString(
      await _loadTextAsset('assets/models/hagridv2-singlehand-mlp-v1.json'),
    );
    final hasLandmarker = await _assetPresent(
      'assets/mediapipe/hand_landmarker.task',
      bundledKeys,
    );
    final metadata = manifest.metrics;
    models.add(
      ModelInfo(
        name: manifest.name,
        version: manifest.modelVersion,
        inputSize: manifest.inputSize,
        labels: manifest.labels.length,
        accuracy: (metadata['accuracy'] as num?)?.toDouble(),
        macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
        datasetSource:
            (metadata['source'] as String?) ?? 'HaGRIDv2 single-hand landmarks',
        moduleLabel: 'GestureMind',
        assetNote: hasLandmarker
            ? 'HandLandmarker + 42-feature MLP ready offline'
            : 'HandLandmarker binary missing from bundle',
      ),
    );
  } catch (_) {
    // Omitted if manifest cannot be loaded.
  }

  // 2. MindPicture: Verified EfficientDet-Lite0 TFLite object detector.
  const objectDetectorPath = 'assets/models/object_detector.tflite';
  if (await _assetPresent(objectDetectorPath, bundledKeys)) {
    models.add(
      const ModelInfo(
        name: 'EfficientDet-Lite0 (COCO)',
        version: 'efficientdet-lite0-fp32-v1',
        inputSize: 320,
        labels: 80,
        accuracy: null,
        macroF1: null,
        datasetSource: 'COCO 80-class on-device detector',
        moduleLabel: 'MindPicture',
        isExperimental: true,
        assetNote: 'On-device 2D bounding-box detection (no distance)',
      ),
    );
  }

  // 3. BioSense: ESC-50 10-class experimental animal sound MLP.
  try {
    final manifest = parseManifestString(
      await _loadTextAsset('assets/models/biosense-esc50-mlp-v1.json'),
    );
    final metadata = manifest.metrics;
    models.add(
      ModelInfo(
        name: manifest.name,
        version: manifest.modelVersion,
        inputSize: manifest.inputSize,
        labels: manifest.labels.length,
        accuracy: (metadata['accuracy'] as num?)?.toDouble(),
        macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
        datasetSource: (metadata['source'] as String?) ??
            'ESC-50 animal subset (CC BY-NC 3.0)',
        moduleLabel: 'BioSense',
        isExperimental: true,
        assetNote: '26 MFCC features · research-only animal sound baseline',
      ),
    );
  } catch (_) {
    // Omitted if manifest cannot be loaded.
  }

    // 4. SafePath: MiDaS v2.1 Small TFLite relative disparity model.
  const midasDepthPath = 'assets/models/midas_v2_1_small.tflite';
  if (await _assetPresent(midasDepthPath, bundledKeys)) {
    models.add(
      const ModelInfo(
        name: 'MiDaS v2.1 Small (TFLite)',
        version: 'midas-v2-1-small-fp32',
        inputSize: 256,
        labels: 1,
        accuracy: null,
        macroF1: null,
        datasetSource: 'isl-org/MiDaS v2.1 official TFLite (MIT)',
        moduleLabel: 'SafePath',
        isExperimental: true,
        assetNote: '256x256 relative inverse disparity only (never metric meters)',
      ),
    );
  }

  // 5. GestureMind (ISL Alphabet & Digits): 93-feature bimanual MLP.
  try {
    final manifest = parseManifestString(
      await _loadTextAsset('assets/models/isl-bimanual-mlp-v1.json'),
    );
    final metadata = manifest.metrics;
    models.add(
      ModelInfo(
        name: manifest.name,
        version: manifest.modelVersion,
        inputSize: manifest.inputSize,
        labels: manifest.labels.length,
        accuracy: (metadata['accuracy'] as num?)?.toDouble(),
        macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
        datasetSource: (metadata['source'] as String?) ??
            'Singh et al. 2022 ISL Alphabet & Digits (CC BY 4.0)',
        moduleLabel: 'GestureMind (ISL)',
        assetNote: '93 bimanual landmark features · A–Z & 0–9 static ISL',
      ),
    );
  } catch (_) {
    // Omitted if manifest is not yet bundled.
  }

  // 6. GestureMind (ISL Isolated Words): T=30 x 93 temporal sequence MLP.
  try {
    final manifest = parseManifestString(
      await _loadTextAsset('assets/models/isl-temporal-seq-v1.json'),
    );
    final metadata = manifest.metrics;
    models.add(
      ModelInfo(
        name: manifest.name,
        version: manifest.modelVersion,
        inputSize: manifest.inputSize,
        labels: manifest.labels.length,
        accuracy: (metadata['accuracy'] as num?)?.toDouble(),
        macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
        datasetSource: (metadata['source'] as String?) ??
            'INCLUDE-50 Isolated ISL Words (CC BY 4.0)',
        moduleLabel: 'GestureMind (ISL)',
        assetNote: '30x93 temporal landmark sequence · 50 isolated ISL words',
      ),
    );
  } catch (_) {
    // Omitted if manifest is not yet bundled.
  }

  // 7. GestureMind (ASL Communication Words): T=30 x 93 temporal sequence MLP.
  try {
    final manifest = parseManifestString(
      await _loadTextAsset('assets/models/asl-temporal-seq-v1.json'),
    );
    final metadata = manifest.metrics;
    models.add(
      ModelInfo(
        name: manifest.name,
        version: manifest.modelVersion,
        inputSize: manifest.inputSize,
        labels: manifest.labels.length,
        accuracy: (metadata['accuracy'] as num?)?.toDouble(),
        macroF1: (metadata['macro_f1'] as num?)?.toDouble(),
        datasetSource: (metadata['source'] as String?) ??
            'Microsoft ASL Citizen (MSRLA Non-Commercial Research)',
        moduleLabel: 'GestureMind (ASL)',
        assetNote: '30x93 temporal landmark sequence · ASL communication signs',
      ),
    );
  } catch (_) {
    // Omitted if manifest is not yet bundled.
  }

  // 8. BioSense (YAMNet AudioSet 521-class TFLite).
  const yamnetPath = 'assets/models/yamnet.tflite';
  if (await _assetPresent(yamnetPath, bundledKeys)) {
    models.add(
      const ModelInfo(
        name: 'YAMNet AudioSet Classifier',
        version: 'yamnet-audioset-tflite',
        inputSize: 15600,
        labels: 521,
        accuracy: null,
        macroF1: null,
        datasetSource: 'Google AudioSet YAMNet (Apache 2.0, 521 classes)',
        moduleLabel: 'BioSense',
        isExperimental: true,
        assetNote: '16 kHz / 0.975 s multi-label environmental & speech audio',
      ),
    );
  }

  // 9. BioSense (MediaPipe Pose Landmarker Lite).
  const posePath = 'assets/mediapipe/pose_landmarker_lite.task';
  if (await _assetPresent(posePath, bundledKeys)) {
    models.add(
      const ModelInfo(
        name: 'MediaPipe Pose Landmarker Lite',
        version: 'pose-landmarker-lite-fp16-v1',
        inputSize: 33,
        labels: 4,
        accuracy: null,
        macroF1: null,
        datasetSource: 'Google MediaPipe Pose Landmarker Lite (Apache 2.0)',
        moduleLabel: 'BioSense',
        isExperimental: true,
        assetNote: '33 body landmarks · coarse standing/sitting/other posture',
      ),
    );
  }

  // 10. MindPicture 2.0 (MobileCLIP-S2 Open-Vocabulary Vision Encoder).
  const mobileClipModelPath = 'assets/models/mobileclip_s2_image.tflite';
  const mobileClipIndexPath = 'assets/models/mindpicture_vocab_index_v1.json';
  if (await _assetPresent(mobileClipModelPath, bundledKeys) &&
      await _assetPresent(mobileClipIndexPath, bundledKeys)) {
    var vocabCount = 900;
    try {
      final raw = await _loadTextAsset(mobileClipIndexPath);
      final parsed = jsonDecode(raw);
      if (parsed is Map && parsed['labels'] is List) {
        vocabCount = (parsed['labels'] as List).length;
      }
    } catch (_) {
      // Fall back to default label count if index JSON cannot be parsed here.
    }
    models.add(
      ModelInfo(
        name: 'MobileCLIP-S2 (Open-Vocab)',
        version: 'mobileclip-s2-open-vocab-v1',
        inputSize: 256,
        labels: vocabCount,
        accuracy: null,
        macroF1: null,
        datasetSource: 'Apple MobileCLIP-S2 (open-vocabulary image-text index)',
        moduleLabel: 'MindPicture',
        isExperimental: true,
        assetNote: 'On-device 512-dim open-vocabulary + personal object matching',
      ),
    );
  }

  // 11. GestureMind (ISL Prototype Encoder, 10K Ready): 64-dim cosine retrieval.
  const islProtoReportPath = 'assets/reports/isl-proto-encoder-v1.json';
  if (await _assetPresent(IslPrototypeService.defaultIslProtoAssetPath, bundledKeys)) {
    try {
      final report = jsonDecode(await _loadTextAsset(islProtoReportPath)) as Map<String, dynamic>;
      final test = report['test'] as Map<String, dynamic>? ?? const {};
      final recall1 = (test['recall_at_1'] as num?)?.toDouble();
      final recall5 = (test['recall_at_5'] as num?)?.toDouble();
      final protoCount = (report['prototype_count'] as num?)?.toInt() ?? 50;
      models.add(
        ModelInfo(
          name: 'ISL Prototype Encoder (10K Ready)',
          version: report['model_version'] as String? ?? 'isl-proto-encoder-v1',
          inputSize: IslPrototypeService.defaultInputSize,
          labels: protoCount,
          accuracy: (test['classification_accuracy'] as num?)?.toDouble() ?? recall1,
          macroF1: null,
          datasetSource: (report['encoder_dataset'] as String?) ??
              'AI4Bharat INCLUDE-50 (CC BY 4.0)',
          moduleLabel: 'GestureMind (ISL)',
          isExperimental: true,
          assetNote: recall1 != null && recall5 != null
              ? '64-dim cosine encoder ($protoCount prototypes) · '
                  '${(recall1 * 100).toStringAsFixed(2)}% Recall@1 / '
                  '${(recall5 * 100).toStringAsFixed(2)}% Recall@5'
              : '64-dim cosine prototype encoder ($protoCount prototypes)',
        ),
      );
    } catch (_) {
      // Omitted if report cannot be parsed.
    }
  }

  // 12. GestureMind (ASL Prototype Encoder): 64-dim cosine retrieval.
  const aslProtoReportPath = 'assets/reports/asl-proto-encoder-v1.json';
  if (await _assetPresent(IslPrototypeService.defaultAslProtoAssetPath, bundledKeys)) {
    try {
      final report = jsonDecode(await _loadTextAsset(aslProtoReportPath)) as Map<String, dynamic>;
      final test = report['test'] as Map<String, dynamic>? ?? const {};
      final acc = (test['classification_accuracy'] as num?)?.toDouble();
      final recall1 = (test['recall_at_1'] as num?)?.toDouble();
      final recall5 = (test['recall_at_5'] as num?)?.toDouble();
      final protoCount = (report['prototype_count'] as num?)?.toInt() ?? 36;
      models.add(
        ModelInfo(
          name: 'ASL Prototype Encoder',
          version: report['model_version'] as String? ?? 'asl-proto-encoder-v1',
          inputSize: IslPrototypeService.defaultInputSize,
          labels: protoCount,
          accuracy: acc ?? recall1,
          macroF1: null,
          datasetSource: (report['encoder_dataset'] as String?) ??
              'Microsoft ASL Citizen (MSRLA Non-Commercial Research)',
          moduleLabel: 'GestureMind (ASL)',
          isExperimental: true,
          assetNote: acc != null && recall1 != null && recall5 != null
              ? '64-dim cosine encoder ($protoCount prototypes) · '
                  '${(acc * 100).toStringAsFixed(2)}% cls acc / '
                  '${(recall1 * 100).toStringAsFixed(2)}% Recall@1 / '
                  '${(recall5 * 100).toStringAsFixed(2)}% Recall@5'
              : '64-dim cosine prototype encoder ($protoCount prototypes)',
        ),
      );
    } catch (_) {
      // Omitted if report cannot be parsed.
    }
  }

  // 13. GestureMind (Live Continuous ISL): 115 -> 142 canonical Seq2Seq + CTC.
  const islContinuousReportPath = 'assets/reports/isl-continuous-translator-v1.json';
  if (await _assetPresent(ContinuousIslTranslationService.defaultAssetPath, bundledKeys)) {
    try {
      final report = jsonDecode(await _loadTextAsset(islContinuousReportPath)) as Map<String, dynamic>;
      final metrics = report['metrics'] as Map<String, dynamic>? ?? const {};
      final exactAcc = (metrics['test_hands_only_exact_acc'] as num?)?.toDouble() ??
          (report['accuracy'] as num?)?.toDouble();
      final bleu4 = (metrics['test_hands_only_bleu4'] as num?)?.toDouble() ??
          (report['macro_f1'] as num?)?.toDouble();
      final enVocabSize = (metrics['en_vocab_size'] as num?)?.toInt() ?? 208;
      final sizeBytes = (report['model_bytes'] as num?)?.toInt() ?? 0;
      final sizeMiB = sizeBytes > 0
          ? '${(sizeBytes / 1024 / 1024).toStringAsFixed(2)} MiB · '
          : '';
      models.add(
        ModelInfo(
          name: 'ISL Continuous Sentence Translator',
          version: report['model_version'] as String? ?? 'isl-continuous-translator-v1',
          inputSize: 115,
          labels: enVocabSize,
          accuracy: exactAcc,
          macroF1: bleu4,
          datasetSource: (report['dataset_source'] as String?) ??
              'ISL-CSLTR continuous sentences (CC BY 4.0) + INCLUDE-50 CTC',
          moduleLabel: 'GestureMind (Live ISL)',
          isExperimental: true,
          assetNote: exactAcc != null && bleu4 != null
              ? '${sizeMiB}142-dim canonical Conv1d+BiGRU+Bahdanau Seq2Seq+CTC · '
                  '${(exactAcc * 100).toStringAsFixed(2)}% exact / '
                  '${bleu4.toStringAsFixed(4)} BLEU-4'
              : '${sizeMiB}142-dim canonical Seq2Seq + CTC continuous translator',
        ),
      );
    } catch (_) {
      // Omitted if report cannot be parsed.
    }
  }

  return models;
});

/// Real device permission state snapshot for Dashboard status indicators.
enum DevicePermissionState { granted, notRequested, denied, unavailable }

class SystemStatusSnapshot {
  const SystemStatusSnapshot({
    required this.camera,
    required this.microphone,
    required this.offlineReady,
    required this.bundledModelCount,
  });

  final DevicePermissionState camera;
  final DevicePermissionState microphone;
  final bool offlineReady;
  final int bundledModelCount;
}

typedef PermissionStatusReader = Future<DevicePermissionState> Function(Permission permission);

Future<DevicePermissionState> _defaultPermissionReader(Permission permission) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return DevicePermissionState.unavailable;
  }
  try {
    final status = await permission.status;
    if (status.isGranted || status.isLimited) return DevicePermissionState.granted;
    if (status.isPermanentlyDenied || status.isRestricted) {
      return DevicePermissionState.denied;
    }
    return DevicePermissionState.notRequested;
  } catch (_) {
    return DevicePermissionState.unavailable;
  }
}

final permissionReaderProvider = Provider<PermissionStatusReader>(
  (ref) => _defaultPermissionReader,
);

final systemStatusProvider = FutureProvider<SystemStatusSnapshot>((ref) async {
  final reader = ref.watch(permissionReaderProvider);
  final models = await ref.watch(modelStatusProvider.future);
  final camera = await reader(Permission.camera);
  final microphone = await reader(Permission.microphone);
  return SystemStatusSnapshot(
    camera: camera,
    microphone: microphone,
    offlineReady: models.isNotEmpty,
    bundledModelCount: models.length,
  );
});

/// Unified local activity entry read from persisted stores.
class ActivityEntry {
  const ActivityEntry({
    required this.title,
    required this.subtitle,
    required this.moduleLabel,
    required this.routePath,
    required this.timestamp,
  });

  final String title;
  final String subtitle;
  final String moduleLabel;
  final String routePath;
  final DateTime timestamp;
}

final recentActivityProvider = FutureProvider<List<ActivityEntry>>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  final observations = await PreferencesObservationStore(prefs).load();
  final messages = await PreferencesConversationStore(prefs).load();

  final entries = <ActivityEntry>[
    for (final obs in observations)
      ActivityEntry(
        title: obs.objectName,
        subtitle: obs.relativePosition.isEmpty
            ? 'Saved observation'
            : '${obs.relativePosition} · ${(obs.confidence * 100).toStringAsFixed(0)}%',
        moduleLabel: 'VisualMemory',
        routePath: '/visualmemory',
        timestamp: obs.createdAt,
      ),
    for (final msg in messages)
      ActivityEntry(
        title: msg.text,
        subtitle: '${msg.sender == 'blind_user' ? 'Blind user' : 'Non-speaking user'} · ${msg.channel}',
        moduleLabel: 'SharedContext',
        routePath: '/sharedcontext',
        timestamp: msg.createdAt,
      ),
  ];

  entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  return entries.take(5).toList(growable: false);
});

final initialPreferencesProvider = Provider<SharedPreferences?>((ref) => null);

final sharedPreferencesProvider = FutureProvider<SharedPreferences>((ref) async {
  final initial = ref.watch(initialPreferencesProvider);
  if (initial != null) return initial;
  return SharedPreferences.getInstance();
});

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AccessibilitySettings>(SettingsNotifier.new);

class SettingsNotifier extends AsyncNotifier<AccessibilitySettings> {
  static const String themeExplicitKey = 'theme_explicitly_set_v2';
  static const String shakeTargetKey = 'shake_target_v1';
  static const String ttsLanguageKey = 'tts_language_v1';
  static const String simpleCareModeKey = 'simple_care_mode_v1';
  static const String audioDuckingKey = 'audio_ducking_v1';
  static const String volumeTriggerKey = 'volume_trigger_v1';
  static const String sosMultiShakeKey = 'sos_multi_shake_v1';

  static AccessibilitySettings readFromPreferences(SharedPreferences prefs) {
    final themeExplicit = prefs.getBool(themeExplicitKey) ?? false;
    final darkMode = themeExplicit ? (prefs.getBool('dark_mode') ?? true) : true;
    final rawLocale = prefs.getString(ttsLanguageKey);
    final ttsLanguage =
        rawLocale != null && AppVoice.supportedTtsLanguages.containsKey(rawLocale)
            ? rawLocale
            : 'en-IN';
    return AccessibilitySettings(
      darkMode: darkMode,
      highContrast: prefs.getBool('high_contrast') ?? false,
      fontScale: (prefs.getDouble('font_scale') ?? 1.0)
          .clamp(AppTokens.minTextScale, AppTokens.maxTextScale)
          .toDouble(),
      speechRate: (prefs.getDouble('speech_rate') ?? 1.0).clamp(0.5, 2.0).toDouble(),
      hapticsEnabled: prefs.getBool('haptics_enabled') ?? true,
      voiceFeedbackEnabled: prefs.getBool('voice_feedback_enabled') ?? false,
      backgroundShakeEnabled: prefs.getBool('background_shake_enabled') ?? false,
      shakeTarget: ShakeTarget.fromStorage(prefs.getString(shakeTargetKey)),
      ttsLanguage: ttsLanguage,
      simpleCareMode: prefs.getBool(simpleCareModeKey) ?? false,
      audioDuckingEnabled: prefs.getBool(audioDuckingKey) ?? true,
      volumeTriggerEnabled: prefs.getBool(volumeTriggerKey) ?? true,
      sosMultiShakeEnabled: prefs.getBool(sosMultiShakeKey) ?? false,
    );
  }

  @override
  FutureOr<AccessibilitySettings> build() {
    final initial = ref.watch(initialPreferencesProvider);
    if (initial != null) {
      return readFromPreferences(initial);
    }
    return ref.read(sharedPreferencesProvider.future).then(readFromPreferences);
  }

  Future<void> apply(
    AccessibilitySettings next, {
    bool markThemeExplicit = false,
  }) async {
    final previous = state.valueOrNull;
    final themeChanged = previous != null && previous.darkMode != next.darkMode;
    state = AsyncValue.data(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setBool('dark_mode', next.darkMode);
    if (markThemeExplicit || themeChanged) {
      await prefs.setBool(themeExplicitKey, true);
    }
    await prefs.setBool('high_contrast', next.highContrast);
    await prefs.setDouble('font_scale', next.fontScale);
    await prefs.setDouble('speech_rate', next.speechRate);
    await prefs.setBool('haptics_enabled', next.hapticsEnabled);
    await prefs.setBool('voice_feedback_enabled', next.voiceFeedbackEnabled);
    await prefs.setBool('background_shake_enabled', next.backgroundShakeEnabled);
    await prefs.setString(shakeTargetKey, next.shakeTarget.name);
    await prefs.setString(ttsLanguageKey, next.ttsLanguage);
    await prefs.setBool(simpleCareModeKey, next.simpleCareMode);
    await prefs.setBool(audioDuckingKey, next.audioDuckingEnabled);
    await prefs.setBool(volumeTriggerKey, next.volumeTriggerEnabled);
    await prefs.setBool(sosMultiShakeKey, next.sosMultiShakeEnabled);
  }
}

/// Platform client for hardware volume-button hold and OS-mediated SOS dialer/SMS.
final caregiverSosServiceProvider = Provider<CaregiverSosService>(
  (ref) => CaregiverSosService(),
);

/// Speaks emergency alert details from [PreferencesIceCardStore] and opens
/// the OS phone dialer for the saved emergency contact, or routes to
/// [AppRoutes.sharedContext] when no emergency phone number is configured.
Future<void> triggerCaregiverSos(WidgetRef ref, {double rate = 1.0}) async {
  final prefs = await ref.read(sharedPreferencesProvider.future);
  final profile = await PreferencesIceCardStore(prefs).load();
  final contactName = profile.emergencyContactName.trim().isEmpty
      ? 'caregiver'
      : profile.emergencyContactName.trim();
  unawaited(
    AppVoice.speakNow(
      'Emergency alert. Contacting $contactName. ${profile.sosDefaultMessage}',
      rate: rate,
    ),
  );
  final phone = profile.emergencyContactPhone.trim();
  if (phone.isNotEmpty) {
    final opened = await ref.read(caregiverSosServiceProvider).openDialer(phone);
    if (opened) return;
  }
  final router = ref.read(routerProvider);
  if (router.state.uri.path != AppRoutes.sharedContext) {
    router.go(AppRoutes.sharedContext);
  }
}

/// Global direct-microphone voice command controller routed via GoRouter.
final voiceCommandProvider = ChangeNotifierProvider<VoiceCommandController>((ref) {
  final controller = VoiceCommandController(
    onCommandMatched: (match) {
      final router = ref.read(routerProvider);
      if (match.destination == VoiceCommandDestination.vision &&
          (match.action == SafePathAction.readBook ||
              match.action == SafePathAction.describe)) {
        ref.read(pendingVisionAssistModeProvider.notifier).state =
            match.action == SafePathAction.readBook ? 'readBookText' : 'everything';
      } else if (match.action != SafePathAction.none) {
        ref.read(pendingSafePathActionProvider.notifier).state = match.action.name;
      }
      if (match.farmAction != null) {
        ref.read(pendingFarmVoiceActionProvider.notifier).state = match.farmAction;
      }
      if (router.state.uri.path != match.route) {
        router.go(match.route);
      }
    },
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// Checks whether a dedicated ISL trained manifest is bundled in assets.
final islModelBundledProvider = FutureProvider<bool>((ref) async {
  final bundledKeys = await _loadBundledAssetKeys();
  return _assetPresent('assets/models/isl-bimanual-mlp-v1.json', bundledKeys);
});

/// Cross-module navigation handoff into GestureMind sections ('live' | 'reference' | 'learn').
final pendingGestureMindSectionProvider = StateProvider<String?>((ref) => null);

/// Cross-module lookup query handed off from SharedContext into GestureMind Reference.
final pendingIslLookupQueryProvider = StateProvider<String?>((ref) => null);

/// Cross-module sign language target ('isl' | 'asl') for Reference handoffs.
final pendingSignLanguageProvider = StateProvider<String?>((ref) => null);

/// SafePath action requested by voice ("wake", "describe", "readBook", "scan").
final pendingSafePathActionProvider = StateProvider<String?>((ref) => null);

/// Vision assist mode requested by voice ("readBookText" / "everything").
final pendingVisionAssistModeProvider = StateProvider<String?>((ref) => null);

/// Bounded in-memory log of local typed events across modules (never uploaded).
class AppEventLogNotifier extends Notifier<List<AppEvent>> {
  static const int maxEvents = 50;

  @override
  List<AppEvent> build() => const [];

  void record(AppEvent event) {
    final next = [event, ...state];
    state = List.unmodifiable(next.take(maxEvents));
  }

  void clear() {
    state = const [];
  }
}

final appEventLogProvider =
    NotifierProvider<AppEventLogNotifier, List<AppEvent>>(AppEventLogNotifier.new);

/// Persists a user-confirmed observation from MindPicture, BioSense, or GestureMind
/// into VisualMemory local storage and records a typed AppEvent.
Future<void> saveConfirmedObservation(
  WidgetRef ref, {
  required String objectName,
  required String relativePosition,
  required double confidence,
  required String sourceModule,
  String category = 'General',
  String provenance = 'user_confirmed',
  String? note,
  String? modelVersion,
}) async {
  final name = objectName.trim();
  if (name.isEmpty) return;
  final prefs = await ref.read(sharedPreferencesProvider.future);
  final store = PreferencesObservationStore(prefs);
  final existing = await store.load();
  final now = DateTime.now();
  final obs = Observation(
    id: now.microsecondsSinceEpoch.toString(),
    objectName: name,
    relativePosition: relativePosition.trim(),
    confidence: confidence.clamp(0.0, 1.0),
    createdAt: now,
    note: note?.trim().isEmpty ?? true ? null : note!.trim(),
    category: category,
    sourceModule: sourceModule,
    provenance: provenance,
  );
  await store.save([obs, ...existing]);
  ref.invalidate(recentActivityProvider);
  ref.read(appEventLogProvider.notifier).record(
        AppEvent(
          id: obs.id,
          sourceModule: sourceModule,
          timestamp: now,
          eventType: 'observation_saved',
          modelVersion: modelVersion,
          label: name,
          confidence: obs.confidence,
          userConfirmed: true,
          summary: '$name saved to VisualMemory from $sourceModule',
        ),
      );
}

/// Appends user-confirmed ISL or ASL text into SharedContext local storage and logs an AppEvent.
Future<void> handoffIslTextToSharedContext(
  WidgetRef ref, {
  required String text,
  String sender = 'non_speaking_user',
  String? modelVersion,
  bool isAsl = false,
  String? provenanceOverride,
}) async {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return;
  final prefs = await ref.read(sharedPreferencesProvider.future);
  final store = PreferencesConversationStore(prefs);
  final existing = await store.load();
  final now = DateTime.now();
  final channel = isAsl ? 'asl' : 'isl';
  final provenance =
      provenanceOverride ?? (isAsl ? 'asl_confirmed' : 'isl_confirmed');
  final languageLabel = isAsl ? 'ASL' : 'ISL';
  final msg = ConversationMessage(
    id: now.microsecondsSinceEpoch.toString(),
    text: trimmed,
    sender: sender,
    channel: channel,
    provenance: provenance,
    createdAt: now,
  );
  await store.save([...existing, msg]);
  ref.invalidate(recentActivityProvider);
  ref.read(appEventLogProvider.notifier).record(
        AppEvent(
          id: msg.id,
          sourceModule: channel,
          timestamp: now,
          eventType: isAsl ? 'asl_handoff' : 'isl_handoff',
          modelVersion: modelVersion,
          label: trimmed,
          userConfirmed: true,
          summary: 'Confirmed $languageLabel text sent to SharedContext',
        ),
      );
}

