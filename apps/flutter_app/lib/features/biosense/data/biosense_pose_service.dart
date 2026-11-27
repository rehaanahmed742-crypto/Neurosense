import 'dart:async';

import 'package:flutter/services.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import '../domain/pose_estimator.dart';

/// MediaPipe Pose Landmarker (`pose_landmarker_lite.task`) implementation of
/// [PoseEstimator] for BioSense 2.0 Snapshot and Live Vision person posture.
class MediaPipePoseEstimator implements PoseEstimator {
  MediaPipePoseEstimator({
    this.modelAssetPath = 'assets/mediapipe/pose_landmarker_lite.task',
    this.numPoses = 4,
    this.minPoseDetectionConfidence = 0.5,
    Future<Uint8List> Function()? modelBytesLoader,
    Future<PoseLandmarker> Function(PoseLandmarkerOptions options)?
        landmarkerFactory,
    Future<List<DetectedPose>> Function(String imagePath)? testEstimator,
  })  : _modelBytesLoader = modelBytesLoader,
        _landmarkerFactory = landmarkerFactory,
        _testEstimator = testEstimator;

  static const String defaultModelVersion = 'pose-landmarker-lite-fp16-v1';

  final String modelAssetPath;
  final int numPoses;
  final double minPoseDetectionConfidence;
  final Future<Uint8List> Function()? _modelBytesLoader;
  final Future<PoseLandmarker> Function(PoseLandmarkerOptions options)?
      _landmarkerFactory;
  final Future<List<DetectedPose>> Function(String imagePath)? _testEstimator;

  PoseLandmarker? _landmarker;
  Future<void>? _initFuture;
  Uint8List? _cachedModelBytes;
  bool _disposed = false;

  @override
  bool get isModelAvailable => true;

  @override
  String? get modelVersion => defaultModelVersion;

  @override
  Future<void> initialize() async {
    if (_disposed) {
      throw StateError('MediaPipePoseEstimator has been disposed');
    }
    if (_testEstimator != null || _landmarker != null) return;
    _initFuture ??= _createAndStoreLandmarker();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _createAndStoreLandmarker() async {
    final bytes = await _loadModelBytes();
    final options = PoseLandmarkerOptions(
      modelBytes: bytes,
      runningMode: RunningMode.image,
      numPoses: numPoses,
      minPoseDetectionConfidence: minPoseDetectionConfidence,
      delegate: Delegate.cpu,
    );
    final created = _landmarkerFactory != null
        ? await _landmarkerFactory(options)
        : await PoseLandmarker.create(options);
    if (_disposed) {
      await created.dispose();
      return;
    }
    _landmarker = created;
  }

  Future<Uint8List> _loadModelBytes() async {
    if (_cachedModelBytes != null) return _cachedModelBytes!;
    if (_modelBytesLoader != null) {
      return _cachedModelBytes = await _modelBytesLoader();
    }
    final asset = await rootBundle.load(modelAssetPath);
    return _cachedModelBytes = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
  }

  @override
  Future<List<DetectedPose>> estimatePoses(String imagePath) async {
    if (_disposed) {
      throw StateError('MediaPipePoseEstimator has been disposed');
    }
    final estimator = _testEstimator;
    if (estimator != null) {
      return estimator(imagePath);
    }
    return estimateVisionImage(VisionImage.fromFile(imagePath));
  }

  /// Runs pose estimation on an in-memory [VisionImage] (for Live Vision frames).
  Future<List<DetectedPose>> estimateVisionImage(
    VisionImage image, {
    int rotationDegrees = 0,
  }) async {
    if (_disposed) {
      throw StateError('MediaPipePoseEstimator has been disposed');
    }
    await initialize();
    final landmarker = _landmarker;
    if (_disposed || landmarker == null) {
      return const [];
    }
    final result = await landmarker.detect(
      image,
      rotationDegrees: rotationDegrees,
    );
    return mapPoseLandmarkerResult(result);
  }

  /// Converts a MediaPipe [PoseLandmarkerResult] into domain [DetectedPose] values.
  static List<DetectedPose> mapPoseLandmarkerResult(
    PoseLandmarkerResult result,
  ) {
    return List<DetectedPose>.unmodifiable([
      for (final pose in result.poseLandmarks)
        DetectedPose(
          landmarks: List<PoseLandmarkPoint>.unmodifiable([
            for (final lm in pose)
              PoseLandmarkPoint(
                x: lm.x,
                y: lm.y,
                visibility: lm.visibility ?? 1.0,
                presence: lm.presence ?? 1.0,
              ),
          ]),
        ),
    ]);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final landmarker = _landmarker;
    _landmarker = null;
    await landmarker?.dispose();
  }
}
