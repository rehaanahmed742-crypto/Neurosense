import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/inference/manifest_model.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../../gesturemind/data/isl_prototype_service.dart';

class ClassMetric {
  const ClassMetric(this.label, this.precision, this.recall, this.f1);
  final String label;
  final double precision;
  final double recall;
  final double f1;
}

class BioSenseBenchmarkReport {
  const BioSenseBenchmarkReport({
    required this.schema,
    required this.benchmarkId,
    required this.generatedBy,
    required this.esc50TestSamples,
    required this.esc50Accuracy,
    required this.esc50MacroF1,
    required this.esc50License,
    required this.sequenceCount,
    required this.totalFrames,
    required this.countingMae,
    required this.countAccuracy,
    required this.overcountRate,
    required this.undercountRate,
    required this.idSwitches,
    required this.trackFragmentation,
    required this.associationPrecision,
    required this.associationRecall,
    required this.associationF1,
    required this.suppressedScreenDetections,
    required this.suppressedNmsDetections,
    required this.suppressedDuplicateDetections,
    required this.vadCasesEvaluated,
    required this.vadCasesPassed,
    required this.visualDetectionOnDeviceStatus,
    required this.poseEstimationStatus,
    required this.audioVadStatus,
    required this.honestyNotes,
  });

  final String schema;
  final String benchmarkId;
  final String generatedBy;
  final int esc50TestSamples;
  final double esc50Accuracy;
  final double esc50MacroF1;
  final String esc50License;
  final int sequenceCount;
  final int totalFrames;
  final double countingMae;
  final double countAccuracy;
  final double overcountRate;
  final double undercountRate;
  final int idSwitches;
  final int trackFragmentation;
  final double associationPrecision;
  final double associationRecall;
  final double associationF1;
  final int suppressedScreenDetections;
  final int suppressedNmsDetections;
  final int suppressedDuplicateDetections;
  final int vadCasesEvaluated;
  final int vadCasesPassed;
  final String visualDetectionOnDeviceStatus;
  final String poseEstimationStatus;
  final String audioVadStatus;
  final List<String> honestyNotes;

  Map<String, Object?> toDiagnosticJson() => {
        'schema': schema,
        'benchmark_id': benchmarkId,
        'generated_by': generatedBy,
        'esc50_test_samples': esc50TestSamples,
        'esc50_accuracy': esc50Accuracy,
        'esc50_macro_f1': esc50MacroF1,
        'synthetic_tracking': {
          'sequence_count': sequenceCount,
          'total_frames': totalFrames,
          'mean_absolute_count_error': countingMae,
          'count_accuracy': countAccuracy,
          'id_switches': idSwitches,
          'track_fragmentation': trackFragmentation,
          'association_f1': associationF1,
        },
        'synthetic_vad_dsp': {
          'cases_evaluated': vadCasesEvaluated,
          'cases_passed': vadCasesPassed,
        },
        'subsystem_status': {
          'visual_detection_on_device': visualDetectionOnDeviceStatus,
          'pose_estimation': poseEstimationStatus,
          'audio_vad': audioVadStatus,
        },
      };
}

final bioSenseBenchmarkProvider = FutureProvider<BioSenseBenchmarkReport?>((ref) async {
  try {
    final data = await rootBundle.load('assets/reports/biosense-v2-benchmark.json');
    final text = utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final raw = jsonDecode(text) as Map<String, dynamic>;
    final status = raw['subsystem_status'] as Map<String, dynamic>? ?? const {};
    final esc50 = raw['audio_esc50'] as Map<String, dynamic>? ?? const {};
    final trackingRoot =
        raw['synthetic_tracking_and_counting'] as Map<String, dynamic>? ?? const {};
    final counting = trackingRoot['counting'] as Map<String, dynamic>? ?? const {};
    final tracking = trackingRoot['tracking'] as Map<String, dynamic>? ?? const {};
    final guards = trackingRoot['guards'] as Map<String, dynamic>? ?? const {};
    final vad = raw['synthetic_vad_dsp'] as Map<String, dynamic>? ?? const {};
    final notes = (raw['honesty_notes'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();

    return BioSenseBenchmarkReport(
      schema: raw['schema'] as String? ?? 'biosense_v2_benchmark_v1',
      benchmarkId: raw['benchmark_id'] as String? ?? 'biosense-v2-multimodal-benchmark',
      generatedBy: raw['generated_by'] as String? ?? 'scripts/evaluate_biosense_v2.py',
      esc50TestSamples: (esc50['test_samples'] as num?)?.toInt() ?? 0,
      esc50Accuracy: (esc50['accuracy'] as num?)?.toDouble() ?? 0,
      esc50MacroF1: (esc50['macro_f1'] as num?)?.toDouble() ?? 0,
      esc50License: esc50['license'] as String? ?? 'CC BY-NC 3.0',
      sequenceCount: (trackingRoot['sequence_count'] as num?)?.toInt() ?? 0,
      totalFrames: (trackingRoot['total_frames'] as num?)?.toInt() ?? 0,
      countingMae: (counting['mean_absolute_count_error'] as num?)?.toDouble() ?? 0,
      countAccuracy: (counting['count_accuracy'] as num?)?.toDouble() ?? 0,
      overcountRate: (counting['overcount_rate'] as num?)?.toDouble() ?? 0,
      undercountRate: (counting['undercount_rate'] as num?)?.toDouble() ?? 0,
      idSwitches: (tracking['id_switches'] as num?)?.toInt() ?? 0,
      trackFragmentation: (tracking['track_fragmentation'] as num?)?.toInt() ?? 0,
      associationPrecision: (tracking['association_precision'] as num?)?.toDouble() ?? 0,
      associationRecall: (tracking['association_recall'] as num?)?.toDouble() ?? 0,
      associationF1: (tracking['association_f1'] as num?)?.toDouble() ?? 0,
      suppressedScreenDetections: (guards['suppressed_screen_detections'] as num?)?.toInt() ?? 0,
      suppressedNmsDetections: (guards['suppressed_nms_detections'] as num?)?.toInt() ?? 0,
      suppressedDuplicateDetections:
          (guards['suppressed_duplicate_detections'] as num?)?.toInt() ?? 0,
      vadCasesEvaluated: (vad['cases_evaluated'] as num?)?.toInt() ?? 0,
      vadCasesPassed: (vad['cases_passed'] as num?)?.toInt() ?? 0,
      visualDetectionOnDeviceStatus:
          status['visual_detection_on_device'] as String? ?? 'unknown',
      poseEstimationStatus: status['pose_estimation'] as String? ?? 'unknown',
      audioVadStatus: status['audio_vad'] as String? ?? 'unknown',
      honestyNotes: notes,
    );
  } catch (_) {
    return null;
  }
});

class ExperimentReport {
  const ExperimentReport({
    required this.name,
    required this.version,
    required this.inputSize,
    required this.experimentId,
    required this.datasetSource,
    required this.accuracy,
    required this.macroF1,
    required this.trainSamples,
    required this.valSamples,
    required this.testSamples,
    required this.classes,
    required this.confusionMatrix,
    required this.trainedAt,
    this.secondaryMetricLabel = 'Macro-F1',
    this.primaryMetricLabel = 'Accuracy',
    this.classCountLabel = 'classes',
    this.splitDescription = 'signer-independent',
    this.evaluationNote,
    this.classCountOverride,
    this.recallAt1,
    this.recallAt5,
  });

  final String name;
  final String version;
  final int inputSize;
  final String experimentId;
  final String datasetSource;
  final double accuracy;
  final double macroF1;
  final int trainSamples;
  final int valSamples;
  final int testSamples;
  final List<ClassMetric> classes;
  final List<List<int>> confusionMatrix;
  final String trainedAt;
  final String secondaryMetricLabel;
  final String primaryMetricLabel;
  final String classCountLabel;
  final String splitDescription;
  final String? evaluationNote;
  final int? classCountOverride;
  final double? recallAt1;
  final double? recallAt5;

  int get displayClassCount => classCountOverride ?? classes.length;
}

class ModelRegistryEntry {
  const ModelRegistryEntry({
    required this.name,
    required this.modelId,
    required this.module,
    required this.deploymentStatus,
    required this.tone,
    required this.deviceVerification,
    required this.assetSummary,
    required this.dataset,
    required this.license,
    required this.limitations,
  });

  final String name;
  final String modelId;
  final String module;
  final String deploymentStatus;
  final StatusTone tone;
  final String deviceVerification;
  final String assetSummary;
  final String dataset;
  final String license;
  final String limitations;

  Map<String, Object?> toDiagnosticJson() => {
        'name': name,
        'model_id': modelId,
        'module': module,
        'deployment_status': deploymentStatus,
        'device_verification': deviceVerification,
        'asset_summary': assetSummary,
        'dataset': dataset,
        'license': license,
        'limitations': limitations,
      };
}

const List<ModelRegistryEntry> neuroSenseModelRegistry = [
  ModelRegistryEntry(
    name: 'HaGRIDv2 Single-Hand Gesture MLP',
    modelId: 'hagridv2-singlehand-mlp-v1',
    module: 'GestureMind',
    deploymentStatus: 'Trained & Bundled',
    tone: StatusTone.success,
    deviceVerification: 'Device-unverified (pending latest re-test)',
    assetSummary:
        'MediaPipe hand_landmarker.task (7.8 MB) + hagridv2-singlehand-mlp-v1.json (42-float MLP, 11 classes)',
    dataset: 'HaGRIDv2 single-hand landmark annotations (11 generic gestures)',
    license: 'CC BY-SA 4.0',
    limitations:
        'Generic single-hand gestures only (NOT ISL vocabulary). Live device inference is pending latest re-test.',
  ),
  ModelRegistryEntry(
    name: 'EfficientDet-Lite0 (COCO)',
    modelId: 'efficientdet-lite0-fp32-v1',
    module: 'MindPicture',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary: 'object_detector.tflite (13.8 MB) · 80 COCO classes',
    dataset: 'COCO 80-class object detection',
    license: 'Apache 2.0',
    limitations:
        '2D bounding boxes only — no metric distance, depth estimation, or obstacle clearance claims.',
  ),
  ModelRegistryEntry(
    name: 'MobileCLIP-S2 (Open-Vocab)',
    modelId: 'mobileclip-s2-open-vocab-v1',
    module: 'MindPicture',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'mobileclip_s2_image.tflite + mindpicture_vocab_index_v1.json (137.4 MiB + 1.7 MiB · 512-dim × 1,254 everyday object prompts)',
    dataset: 'Apple MobileCLIP-S2 + 1,254-class prompt vocabulary',
    license: 'Apache 2.0',
    limitations:
        'Open-vocabulary cosine retrieval over 2D camera frames only — no metric distance, depth estimation, or safety guarantees; device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'BioSense ESC-50 Animal Sound MLP',
    modelId: 'biosense-esc50-mlp-v1',
    module: 'BioSense',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'biosense-esc50-mlp-v1.json manifest (26 MFCC features, 10 classes, 83 test clips · 43.37% acc / 0.4300 macro-F1)',
    dataset: 'ESC-50 animal subset (400 clips, 10 classes)',
    license: 'CC BY-NC 3.0 (non-commercial research only)',
    limitations:
        'Non-commercial research-only baseline with modest accuracy (43.37% acc / 0.4300 macro-F1). Never for safety alerts or animal translation.',
  ),
  ModelRegistryEntry(
    name: 'BioSense Visual Living-Being Detector & Tracker',
    modelId: 'biosense-efficientdet-tracker-v2',
    module: 'BioSense',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'Reuses object_detector.tflite (13.8 MB) · 11 living COCO classes (person + 10 animals) + session-local IoU/centroid tracker',
    dataset: 'COCO 80-class (filtered to 11 living classes); synthetic tracking benchmark',
    license: 'Apache 2.0',
    limitations:
        '2D boxes only; apparent image motion cannot separate camera shake; no face recognition or cross-session ID; visual detection precision/recall/mAP unmeasured on local mobile camera footage.',
  ),
  ModelRegistryEntry(
    name: 'BioSense Voice Activity Detector (DSP)',
    modelId: 'biosense-vad-dsp-v1',
    module: 'BioSense',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'Pure-Dart 25 ms Hamming frame DSP (RMS, ZCR, 300–3400 Hz speech-band ratio)',
    dataset: 'Signal-processing baseline (no trained weights); synthetic VAD verification',
    license: 'Apache 2.0 (project code)',
    limitations:
        'Coarse speech/no-speech/uncertain only; never identifies or counts speakers.',
  ),
  ModelRegistryEntry(
    name: 'BioSense YAMNet AudioSet Classifier',
    modelId: 'yamnet-audioset-tflite',
    module: 'BioSense',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'yamnet.tflite (3.9 MiB · 16 kHz / 15,600-sample sliding window, 521 AudioSet classes)',
    dataset: 'Google AudioSet YAMNet (521 multi-label audio event classes)',
    license: 'Apache 2.0',
    limitations:
        'Multi-label acoustic event detection only; cannot count speakers or attribute sounds to visible individuals; local mobile accuracy unmeasured.',
  ),
  ModelRegistryEntry(
    name: 'BioSense Human Posture (MediaPipe Pose Landmarker Lite)',
    modelId: 'pose-landmarker-lite-fp16-v1',
    module: 'BioSense',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'pose_landmarker_lite.task (5.5 MiB · 33 landmarks) + CoarsePostureClassifier (standing, sitting, other, unknown)',
    dataset: 'Google MediaPipe Pose Landmarker Lite',
    license: 'Apache 2.0',
    limitations:
        'Coarse posture only when landmarks pass visibility >= 0.5 and match an unambiguous person box; never claims medical assessment or injury detection.',
  ),
  ModelRegistryEntry(
    name: 'ISL Alphabet & Numbers',
    modelId: 'isl-bimanual-mlp-v1',
    module: 'GestureMind (ISL)',
    deploymentStatus: 'Trained & Bundled',
    tone: StatusTone.success,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'isl-bimanual-mlp-v1.json (710 KB · 93 bimanual features, 36 classes · 75.63% acc / 0.7621 macro-F1)',
    dataset: 'Singh et al. 2022 ISL Alphabet & Digits (12,960 samples, 6 cohorts)',
    license: 'CC BY 4.0',
    limitations:
        'Static A–Z & 0–9 only (no dynamic J/Z trajectories); cohort-grouped split (per-subject IDs absent in dataset); device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'ISL Isolated Words',
    modelId: 'isl-temporal-seq-v1',
    module: 'GestureMind (ISL)',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'isl-temporal-seq-v1.json (11.5 MiB · 30x93 temporal landmarks, 50 classes · 22.47% acc / 0.1805 macro-F1)',
    dataset: 'AI4Bharat INCLUDE-50 (869 extracted clips across 50 words, official split)',
    license: 'CC BY 4.0',
    limitations:
        'Experimental low-sample 30x93 temporal MLP baseline (22.47% test acc / 0.1805 macro-F1 across 50 classes; 2.00% random chance); device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'ISL Prototype Encoder (10K Ready)',
    modelId: 'isl-proto-encoder-v1',
    module: 'GestureMind (ISL)',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'isl-proto-encoder-v1.json (22.6 MiB · 30x93 → 64-dim cosine encoder, 50 prototypes · 39.89% Recall@1 / 73.03% Recall@5)',
    dataset: 'AI4Bharat INCLUDE-50 (869 extracted clips across 50 words, official split)',
    license: 'CC BY 4.0',
    limitations:
        '39.89% Recall@1 / 73.03% Recall@5 across 50 INCLUDE-50 prototypes, 10K-ready metric encoder. External one-shot dictionary prototypes lack independent multi-signer validation; device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'ASL Communication Words',
    modelId: 'asl-temporal-seq-v1',
    module: 'GestureMind (ASL)',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'asl-temporal-seq-v1.json (11.5 MiB · 30x93 temporal landmarks, 36 classes · 16.63% acc / 0.1694 macro-F1)',
    dataset: 'Microsoft ASL Citizen curated 36-word subset (1,155 clips, 44 signers, zero signer overlap)',
    license: 'MSRLA Non-Commercial Research Only',
    limitations:
        'Experimental 30x93 MLP baseline (16.63% test acc across 36 classes on 475 unseen-signer clips; 2.78% random chance). Non-commercial research only; device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'ASL Prototype Encoder',
    modelId: 'asl-proto-encoder-v1',
    module: 'GestureMind (ASL)',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'asl-proto-encoder-v1.json (22.6 MiB · 30x93 → 64-dim cosine encoder, 36 prototypes · 18.32% cls acc / 15.37% Recall@1 / 44.21% Recall@5)',
    dataset: 'Microsoft ASL Citizen curated 36-word subset (1,155 clips, 44 signers, zero signer overlap)',
    license: 'MSRLA Non-Commercial Research Only',
    limitations:
        '18.32% cls acc / 15.37% Recall@1 / 44.21% Recall@5 across 36 ASL Citizen prototypes, MSRLA Non-Commercial Research. Non-commercial research only; device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'ISL Continuous Sentence Recognition & English Translation',
    modelId: 'isl-continuous-translator-v6',
    module: 'GestureMind (Live ISL)',
    deploymentStatus: 'Trained & Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary:
        'isl-continuous-translator-v6.json (2.13 MiB · 115-dim -> 142-dim canonical Conv1d+BiGRU+Bahdanau Seq2Seq+CTC, 208 EN / 229 CTC tokens)',
    dataset:
        'ISL-CSLTR continuous sentences (100 spoken sentences, 684 clean recordings; 509 train / 85 val / 90 test) + INCLUDE-50 train CTC stream',
    license: 'CC BY 4.0',
    limitations:
        'CLOSED SET: 100 ISL-CSLTR sentences; signer independence is unverified. '
        'Historical scores use held-out takes of the same sentences, and CTC targets '
        'were derived from English rather than verified ISL glosses. '
        'Real-world meaning preservation and unknown-sign coverage are unmeasured. '
        'Output is an unverified draft until the signer confirms it; device-unverified.',
  ),
  ModelRegistryEntry(
    name: 'SafePath Monocular Depth',
    modelId: 'midas-v2-1-small-fp32',
    module: 'SafePath',
    deploymentStatus: 'Bundled / Experimental',
    tone: StatusTone.warning,
    deviceVerification: 'Device-unverified',
    assetSummary: 'midas_v2_1_small.tflite (63.3 MB) · 256x256 relative disparity',
    dataset: 'MiDaS v2.1 Small official release (isl-org/MiDaS)',
    license: 'MIT',
    limitations:
        'Relative inverse depth is not metric distance. Fails on glass, low light, and drop-offs; never replaces a white cane, guide dog, or mobility aid.',
  ),
];

final experimentReportsProvider = FutureProvider<List<ExperimentReport>>((ref) async {
  const pairs = [
    (
      manifest: 'assets/models/hagridv2-singlehand-mlp-v1.json',
      report: 'assets/reports/hagridv2-singlehand-mlp-v1.json',
    ),
    (
      manifest: 'assets/models/biosense-esc50-mlp-v1.json',
      report: 'assets/reports/biosense-esc50-mlp-v1.json',
    ),
    (
      manifest: 'assets/models/isl-bimanual-mlp-v1.json',
      report: 'assets/reports/isl-bimanual-mlp-v1.json',
    ),
    (
      manifest: 'assets/models/isl-temporal-seq-v1.json',
      report: 'assets/reports/isl-temporal-seq-v1.json',
    ),
    (
      manifest: 'assets/models/asl-temporal-seq-v1.json',
      report: 'assets/reports/asl-temporal-seq-v1.json',
    ),
  ];
  final reports = <ExperimentReport>[];
  for (final pair in pairs) {
    try {
      final manifestRaw = await rootBundle.loadString(pair.manifest);
      final manifest = manifestRaw.length > 512 * 1024
          ? await compute(parseManifestString, manifestRaw)
          : parseManifestString(manifestRaw);
      final raw = jsonDecode(await rootBundle.loadString(pair.report)) as Map<String, dynamic>;
      final test = raw['test'] as Map<String, dynamic>;
      final split = raw['split'] as Map<String, dynamic>;
      final labels = (test['labels'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
      final precisions = (test['precision'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final recalls = (test['recall'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final f1s = (test['f1'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      final perClassMap = test['per_class'] as Map<String, dynamic>?;
      final classes = <ClassMetric>[
        for (var i = 0; i < labels.length; i++)
          if (perClassMap != null && perClassMap[labels[i]] is Map<String, dynamic>)
            ClassMetric(
              labels[i],
              ((perClassMap[labels[i]] as Map<String, dynamic>)['precision'] as num?)?.toDouble() ?? 0,
              ((perClassMap[labels[i]] as Map<String, dynamic>)['recall'] as num?)?.toDouble() ?? 0,
              ((perClassMap[labels[i]] as Map<String, dynamic>)['f1'] as num?)?.toDouble() ?? 0,
            )
          else
            ClassMetric(
              labels[i],
              i < precisions.length ? precisions[i] : 0,
              i < recalls.length ? recalls[i] : 0,
              i < f1s.length ? f1s[i] : 0,
            ),
      ];
      final trainedAt = raw['trained_at'] as String? ??
          manifest.metrics['trained_at'] as String? ??
          '';
      reports.add(
        ExperimentReport(
          name: manifest.name,
          version: manifest.modelVersion,
          inputSize: manifest.inputSize,
          experimentId: raw['experiment_id'] as String? ?? manifest.modelVersion,
          datasetSource: raw['dataset_source'] as String? ?? 'Bundled model',
          accuracy: (test['accuracy'] as num?)?.toDouble() ?? 0,
          macroF1: (test['macro_f1'] as num?)?.toDouble() ?? 0,
          trainSamples: split['train_samples'] as int? ?? 0,
          valSamples: split['val_samples'] as int? ?? 0,
          testSamples: split['test_samples'] as int? ?? 0,
          classes: classes,
          confusionMatrix: (test['confusion_matrix'] as List<dynamic>? ?? [])
              .map((row) => (row as List<dynamic>).map((v) => (v as num).toInt()).toList())
              .toList(),
          trainedAt: trainedAt,
        ),
      );
    } catch (_) {
      // Missing reports are surfaced honestly by the UI, never fabricated.
    }
  }

  const protoPairs = [
    (
      name: 'ISL Prototype Encoder (10K Ready)',
      manifest: IslPrototypeService.defaultIslProtoAssetPath,
      report: 'assets/reports/isl-proto-encoder-v1.json',
    ),
    (
      name: 'ASL Prototype Encoder',
      manifest: IslPrototypeService.defaultAslProtoAssetPath,
      report: 'assets/reports/asl-proto-encoder-v1.json',
    ),
  ];
  for (final pair in protoPairs) {
    try {
      // Confirm prototype asset exists in bundle, then read lightweight report JSON
      // to avoid decoding 23 MB prototype weight matrices on Research Lab load.
      await rootBundle.load(pair.manifest);
      final raw = jsonDecode(await rootBundle.loadString(pair.report)) as Map<String, dynamic>;
      final test = raw['test'] as Map<String, dynamic>;
      final split = raw['split'] as Map<String, dynamic>;
      final recall1 = (test['recall_at_1'] as num?)?.toDouble() ?? 0;
      final recall5 = (test['recall_at_5'] as num?)?.toDouble() ?? 0;
      final clsAcc = (test['classification_accuracy'] as num?)?.toDouble() ?? recall1;
      final modelVersion = raw['model_version'] as String? ?? 'proto-encoder-v1';
      final protoCount = (raw['prototype_count'] as num?)?.toInt() ?? 0;
      reports.add(
        ExperimentReport(
          name: pair.name,
          version: modelVersion,
          inputSize: IslPrototypeService.defaultInputSize,
          experimentId: raw['experiment_id'] as String? ?? modelVersion,
          datasetSource: raw['encoder_dataset'] as String? ?? 'Bundled prototype encoder',
          accuracy: clsAcc,
          macroF1: recall5,
          secondaryMetricLabel: 'Recall@5',
          classCountOverride: protoCount,
          recallAt1: recall1,
          recallAt5: recall5,
          trainSamples: split['train_samples'] as int? ?? 0,
          valSamples: split['val_samples'] as int? ?? 0,
          testSamples: split['test_samples'] as int? ?? 0,
          classes: const [],
          confusionMatrix: const [],
          trainedAt: raw['trained_at'] as String? ?? '',
        ),
      );
    } catch (_) {
      // Missing prototype reports are surfaced honestly by the UI, never fabricated.
    }
  }
  // Continuous ISL-to-English translator report (read report JSON cleanly
  // without loading full float16 tensor weights on Research Lab screen open).
  try {
    await rootBundle.load('assets/models/isl-continuous-translator-v6.json');
    final raw = jsonDecode(
      await rootBundle.loadString('assets/reports/isl-continuous-translator-v6.json'),
    ) as Map<String, dynamic>;
    final metrics = raw['metrics'] as Map<String, dynamic>? ?? const {};
    final split = raw['split'] as Map<String, dynamic>? ?? const {};
    final bleuValue = metrics['test_hands_only_bleu4'];
    final exactValue = metrics['test_hands_only_exact_acc'];
    if (bleuValue is! num || exactValue is! num) {
      throw const FormatException('Continuous report is missing take-split metrics');
    }
    final bleu4 = bleuValue.toDouble();
    final exactAcc = exactValue.toDouble();
    final enVocabSize = (metrics['en_vocab_size'] as num?)?.toInt() ?? 0;
    reports.add(
      ExperimentReport(
        name: 'ISL Continuous Sentence Translator',
        version: raw['model_version'] as String? ?? 'isl-continuous-translator-v6',
        inputSize: 115,
        experimentId:
            raw['experiment_id'] as String? ?? 'isl-continuous-translator',
        datasetSource:
            raw['dataset_source'] as String? ?? 'ISL-CSLTR (CC BY 4.0)',
        accuracy: exactAcc,
        macroF1: bleu4,
        primaryMetricLabel: 'Take-split exact match',
        secondaryMetricLabel: 'Take-split BLEU-4',
        classCountLabel: 'English tokens',
        splitDescription: 'recording takes; signer independence unverified',
        evaluationNote: 'Historical take-split results only. CTC targets were derived '
            'from English; gloss WER and signer-independent accuracy are not verified.',
        classCountOverride: enVocabSize,
        trainSamples: split['train_samples'] as int? ?? 0,
        valSamples: split['val_samples'] as int? ?? 0,
        testSamples: split['test_samples'] as int? ?? 0,
        classes: const [],
        confusionMatrix: const [],
        trainedAt: raw['trained_at'] as String? ?? '',
      ),
    );
  } catch (_) {
    // Missing reports are surfaced honestly by the UI, never fabricated.
  }

  return reports;
});

class ResearchLabScreen extends ConsumerWidget {
  const ResearchLabScreen({super.key});

  /// Builds a strictly non-sensitive diagnostic payload. Never reads camera,
  /// microphone, observation, or conversation stores.
  static String buildDiagnosticJson({
    required List<ExperimentReport> reports,
    required List<ModelInfo> bundledModels,
    required SystemStatusSnapshot? systemStatus,
    BioSenseBenchmarkReport? bioSenseBenchmark,
  }) {
    final payload = <String, Object?>{
      'schema': 'neurosense_x_local_diagnostic_v1',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'privacy_notice':
          'Contains model versions, evaluation metrics, and non-sensitive system readiness only. Excludes camera, microphone, observation, and conversation data.',
      'system_readiness': {
        'offline_ready': systemStatus?.offlineReady ?? bundledModels.isNotEmpty,
        'bundled_model_count': systemStatus?.bundledModelCount ?? bundledModels.length,
        'camera_permission': systemStatus?.camera.name ?? 'unknown',
        'microphone_permission': systemStatus?.microphone.name ?? 'unknown',
      },
      'bundled_models': [
        for (final m in bundledModels)
          {
            'name': m.name,
            'version': m.version,
            'module': m.moduleLabel,
            'input_size': m.inputSize,
            'labels': m.labels,
            'accuracy': m.accuracy,
            'macro_f1': m.macroF1,
            'experimental': m.isExperimental,
          },
      ],
      'model_registry': [
        for (final entry in neuroSenseModelRegistry) entry.toDiagnosticJson(),
      ],
      'experiment_reports': [
        for (final r in reports)
          {
            'experiment_id': r.experimentId,
            'name': r.name,
            'version': r.version,
            'input_size': r.inputSize,
            'class_count': r.displayClassCount,
            'class_count_label': r.classCountLabel,
            if (r.primaryMetricLabel == 'Accuracy') 'accuracy': r.accuracy,
            if (r.primaryMetricLabel != 'Accuracy') 'reported_primary_metric': {
              'label': r.primaryMetricLabel,
              'value': r.accuracy,
            },
            if (r.secondaryMetricLabel == 'Macro-F1') 'macro_f1': r.macroF1,
            if (r.secondaryMetricLabel != 'Macro-F1') 'reported_secondary_metric': {
              'label': r.secondaryMetricLabel,
              'value': r.macroF1,
            },
            'split_description': r.splitDescription,
            if (r.evaluationNote != null) 'evaluation_note': r.evaluationNote,
            if (r.recallAt1 != null) 'recall_at_1': r.recallAt1,
            if (r.recallAt5 != null) 'recall_at_5': r.recallAt5,
            'train_samples': r.trainSamples,
            'val_samples': r.valSamples,
            'test_samples': r.testSamples,
            'trained_at': r.trainedAt,
          },
      ],
      if (bioSenseBenchmark != null)
        'biosense_v2_benchmark': bioSenseBenchmark.toDiagnosticJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> _exportDiagnostic(
    BuildContext context, {
    required List<ExperimentReport> reports,
    required List<ModelInfo> bundledModels,
    required SystemStatusSnapshot? systemStatus,
    BioSenseBenchmarkReport? bioSenseBenchmark,
  }) async {
    final jsonText = buildDiagnosticJson(
      reports: reports,
      bundledModels: bundledModels,
      systemStatus: systemStatus,
      bioSenseBenchmark: bioSenseBenchmark,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Local diagnostic JSON copied to clipboard'),
      ),
    );
    await showAppSheet<void>(
      context: context,
      title: 'Local Diagnostic Export',
      children: [
        Text(
          'Copied to clipboard. This export contains only model versions, '
          'evaluation metrics, and non-sensitive system readiness status — '
          'never camera, microphone, observation, or conversation text.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceM),
        Container(
          padding: const EdgeInsets.all(AppTokens.spaceM),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          ),
          child: SelectableText(
            jsonText,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        SecondaryAction(
          label: 'Close',
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reports = ref.watch(experimentReportsProvider);
    final bioSenseBenchmark = ref.watch(bioSenseBenchmarkProvider);
    final bundledModels = ref.watch(modelStatusProvider);
    final systemStatus = ref.watch(systemStatusProvider);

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
                  Icon(Icons.science_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(child: Text('Research Lab', style: theme.textTheme.headlineMedium)),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Real committed experiments', tone: StatusTone.success),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Numeric metrics below are read from the committed evaluation report '
                'and bundled model manifest. Registry summaries are descriptive text, '
                'not measured results; where a capability is unverified, it is labelled '
                'as such rather than claimed.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppTokens.spaceXL),
              reports.when(
                loading: () => const LoadingState(message: 'Reading experiment reports…'),
                error: (error, _) => ErrorState(message: 'Could not read reports: $error'),
                data: (items) {
                  if (items.isEmpty) {
                    return const EmptyState(
                      icon: Icons.description_outlined,
                      title: 'No reports bundled',
                      message: 'This build does not include evaluation reports.',
                    );
                  }
                  return Column(
                    children: [
                      for (final report in items) ...[
                        _reportCard(theme, report),
                        const SizedBox(height: AppTokens.spaceL),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: AppTokens.spaceL),
              bioSenseBenchmark.when(
                loading: () => const LoadingState(
                  message: 'Reading BioSense 2.0 subsystem benchmark…',
                ),
                error: (error, _) => ErrorState(
                  message: 'Could not read BioSense 2.0 benchmark: $error',
                ),
                data: (benchmark) {
                  if (benchmark == null) {
                    return const EmptyState(
                      icon: Icons.assessment_outlined,
                      title: 'BioSense 2.0 benchmark not bundled',
                      message:
                          'Run scripts/evaluate_biosense_v2.py to generate assets/reports/biosense-v2-benchmark.json.',
                    );
                  }
                  return _bioSenseBenchmarkCard(theme, benchmark);
                },
              ),
              const SizedBox(height: AppTokens.spaceL),
              const SectionHeader(
                title: 'Model Registry & Transparency',
                subtitle:
                    'Honest deployment status, bundle integrity/size, dataset, licence, '
                    'limitations, and device verification for every NeuroSense X model.',
              ),
              const SizedBox(height: AppTokens.spaceM),
              for (final entry in neuroSenseModelRegistry) ...[
                _registryCard(theme, entry),
                const SizedBox(height: AppTokens.spaceM),
              ],
              const SizedBox(height: AppTokens.spaceL),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Local Diagnostic Export', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppTokens.spaceXS),
                    Text(
                      'Export model versions, evaluation metrics, and non-sensitive system '
                      'readiness status as JSON. User camera, microphone, observation, and '
                      'conversation text are never included.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    PrimaryAction(
                      label: 'Copy diagnostic JSON',
                      icon: Icons.copy_all_outlined,
                      expand: true,
                      onPressed: () => _exportDiagnostic(
                        context,
                        reports: reports.valueOrNull ?? const [],
                        bundledModels: bundledModels.valueOrNull ?? const [],
                        systemStatus: systemStatus.valueOrNull,
                        bioSenseBenchmark: bioSenseBenchmark.valueOrNull,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bioSenseBenchmarkCard(ThemeData theme, BioSenseBenchmarkReport benchmark) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BioSense 2.0 Subsystem Evaluation Breakdown',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Loaded from assets/reports/biosense-v2-benchmark.json · ${benchmark.generatedBy}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              const StatusPill(label: 'Mixed real + synthetic', tone: StatusTone.warning),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          _registryRow(
            theme,
            'ESC-50 animal audio (held-out test)',
            '${(benchmark.esc50Accuracy * 100).toStringAsFixed(2)}% acc · '
                '${benchmark.esc50MacroF1.toStringAsFixed(4)} macro-F1 · '
                '${benchmark.esc50TestSamples} clips · ${benchmark.esc50License}',
          ),
          _registryRow(
            theme,
            'Tracking & counting (synthetic)',
            'MAE ${benchmark.countingMae.toStringAsFixed(4)} · '
                'Count acc ${(benchmark.countAccuracy * 100).toStringAsFixed(1)}% · '
                'Overcount ${(benchmark.overcountRate * 100).toStringAsFixed(1)}% · '
                'Undercount ${(benchmark.undercountRate * 100).toStringAsFixed(1)}% · '
                'Assoc F1 ${benchmark.associationF1.toStringAsFixed(4)} '
                '(P ${benchmark.associationPrecision.toStringAsFixed(2)} / '
                'R ${benchmark.associationRecall.toStringAsFixed(2)}) · '
                'ID switches ${benchmark.idSwitches} · '
                'Fragmentation ${benchmark.trackFragmentation} '
                '(${benchmark.sequenceCount} sequences, ${benchmark.totalFrames} frames)',
          ),
          _registryRow(
            theme,
            'Guard suppressions (synthetic)',
            '${benchmark.suppressedScreenDetections} screen-contained · '
                '${benchmark.suppressedNmsDetections} NMS · '
                '${benchmark.suppressedDuplicateDetections} duplicate',
          ),
          _registryRow(
            theme,
            'Voice activity DSP (synthetic)',
            '${benchmark.vadCasesPassed}/${benchmark.vadCasesEvaluated} synthetic checks passed · '
                '${benchmark.audioVadStatus}',
          ),
          _registryRow(
            theme,
            'Mobile camera vision',
            benchmark.visualDetectionOnDeviceStatus,
          ),
          _registryRow(
            theme,
            'Pose estimation',
            benchmark.poseEstimationStatus,
          ),
        ],
      ),
    );
  }

  Widget _registryCard(ThemeData theme, ModelRegistryEntry entry) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${entry.modelId} · ${entry.module}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppTokens.spaceS),
              StatusPill(label: entry.deploymentStatus, tone: entry.tone),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          _registryRow(theme, 'Bundle & size', entry.assetSummary),
          _registryRow(theme, 'Dataset', entry.dataset),
          _registryRow(theme, 'Licence', entry.license),
          _registryRow(theme, 'Device verification', entry.deviceVerification),
          _registryRow(theme, 'Limitations', entry.limitations),
        ],
      ),
    );
  }

  Widget _registryRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }

  Widget _reportCard(ThemeData theme, ExperimentReport report) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(report.name, style: theme.textTheme.titleLarge),
          Text(
            '${report.version} · ${report.inputSize} inputs · ${report.displayClassCount} ${report.classCountLabel}',
            style: theme.textTheme.bodySmall,
          ),
          if (report.trainedAt.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Trained at: ${report.trainedAt}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceL),
          Row(
            children: [
              Expanded(
                child: _metric(theme, report.primaryMetricLabel, '${(report.accuracy * 100).toStringAsFixed(2)}%'),
              ),
              Expanded(
                child: _metric(
                  theme,
                  report.secondaryMetricLabel,
                  report.secondaryMetricLabel == 'Recall@5'
                      ? '${(report.macroF1 * 100).toStringAsFixed(2)}%'
                      : report.macroF1.toStringAsFixed(4),
                ),
              ),
            ],
          ),
          if (report.recallAt1 != null) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              'Recall@1: ${(report.recallAt1! * 100).toStringAsFixed(2)}% · '
              'Recall@5: ${((report.recallAt5 ?? report.macroF1) * 100).toStringAsFixed(2)}%',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Split: ${report.trainSamples} train / ${report.valSamples} validation / '
            '${report.testSamples} test (${report.splitDescription})',
            style: theme.textTheme.bodyMedium,
          ),
          if (report.evaluationNote != null) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text(report.evaluationNote!, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Source: ${report.datasetSource}',
            style: theme.textTheme.bodySmall,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppTokens.spaceM),
          if (report.classes.isNotEmpty)
            ExpansionTile(
              title: const Text('Per-class metrics'),
              children: [
                for (final metric in report.classes)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceL,
                      vertical: AppTokens.spaceXS,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(metric.label)),
                        Text(
                          'P ${metric.precision.toStringAsFixed(2)}  '
                          'R ${metric.recall.toStringAsFixed(2)}  '
                          'F1 ${metric.f1.toStringAsFixed(2)}',
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          if (report.confusionMatrix.isNotEmpty)
            ExpansionTile(
              title: const Text('Confusion matrix'),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: [
                      const DataColumn(label: Text('actual \\ pred')),
                      for (final metric in report.classes)
                        DataColumn(label: Text(metric.label)),
                    ],
                    rows: [
                      for (var i = 0; i < report.confusionMatrix.length; i++)
                        DataRow(cells: [
                          DataCell(
                            Text(
                              i < report.classes.length
                                  ? report.classes[i].label
                                  : 'class_$i',
                            ),
                          ),
                          for (final value in report.confusionMatrix[i])
                            DataCell(Text(value.toString())),
                        ]),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _metric(ThemeData theme, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, style: theme.textTheme.headlineMedium?.copyWith(color: theme.colorScheme.primary)),
      ],
    );
  }
}
