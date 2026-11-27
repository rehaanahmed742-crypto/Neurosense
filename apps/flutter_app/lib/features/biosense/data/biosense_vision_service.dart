import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../gesturemind/data/camera_frame_conversion.dart';
import '../../gesturemind/presentation/preview_transform.dart';
import '../../mindpicture/data/object_detection.dart';

/// Narrow camera session boundary so BioSense vision pipelines can be tested
/// without platform camera channels. Lifecycle is owned by the controller.
abstract class BioSenseCameraSession {
  CameraController? get controller;
  CameraDescription get description;
  DeviceOrientation get deviceOrientation;
  bool get isStreamingImages;
  Future<void> initialize();
  Future<void> startImageStream(void Function(CameraImage image) onAvailable);
  Future<void> stopImageStream();
  Future<String> takePicture();
  Future<void> dispose();
}

/// Real [CameraController]-backed session for BioSense Live Vision, Multimodal,
/// and Snapshot capture.
class CameraBioSenseSession implements BioSenseCameraSession {
  CameraBioSenseSession(this._controller);

  final CameraController _controller;

  /// Requests camera permission and constructs a back-camera session without
  /// holding any shared or competing global camera instance.
  static Future<CameraBioSenseSession> createDefault({
    Future<bool> Function()? permissionRequester,
    Future<List<CameraDescription>> Function()? cameraEnumerator,
  }) async {
    final granted = permissionRequester != null
        ? await permissionRequester()
        : (await Permission.camera.request()).isGranted;
    if (!granted) {
      throw const CameraPermissionException('Camera permission denied');
    }

    final cameras = cameraEnumerator != null
        ? await cameraEnumerator()
        : await availableCameras();
    if (cameras.isEmpty) {
      throw StateError('No camera available');
    }

    final back = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );

    final controller = CameraController(
      back,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
          ? ImageFormatGroup.yuv420
          : ImageFormatGroup.bgra8888,
    );
    return CameraBioSenseSession(controller);
  }

  @override
  CameraController? get controller => _controller;

  @override
  CameraDescription get description => _controller.description;

  @override
  DeviceOrientation get deviceOrientation => _controller.value.deviceOrientation;

  @override
  bool get isStreamingImages => _controller.value.isStreamingImages;

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) =>
      _controller.startImageStream(onAvailable);

  @override
  Future<void> stopImageStream() => _controller.stopImageStream();

  @override
  Future<String> takePicture() async {
    final file = await _controller.takePicture();
    return file.path;
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Injectable object detector abstraction supporting both MediaPipe
/// [RunningMode.liveStream] and still-image [RunningMode.image].
abstract class BioSenseLiveDetector {
  Stream<DetectionResult> get results;
  Future<void> initialize({RunningMode runningMode = RunningMode.liveStream});
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  });
  Future<DetectionResult> detectFile(String imagePath, {int rotationDegrees = 0});
  Future<void> dispose();
}

/// MediaPipe-backed detector reusing `assets/models/object_detector.tflite`
/// and mapping results to `mindpicture`'s [DetectionResult]/[DetectedObject].
class MediaPipeBioSenseLiveDetector implements BioSenseLiveDetector {
  MediaPipeBioSenseLiveDetector({
    this.modelAssetPath = 'assets/models/object_detector.tflite',
    this.maxResults = 15,
    this.scoreThreshold = 0.30,
    Future<Uint8List> Function()? modelBytesLoader,
    Future<ObjectDetector> Function(ObjectDetectorOptions options)?
        detectorFactory,
  })  : _modelBytesLoader = modelBytesLoader,
        _detectorFactory = detectorFactory;

  final String modelAssetPath;
  final int maxResults;
  final double scoreThreshold;
  final Future<Uint8List> Function()? _modelBytesLoader;
  final Future<ObjectDetector> Function(ObjectDetectorOptions options)?
      _detectorFactory;

  final StreamController<DetectionResult> _resultsController =
      StreamController<DetectionResult>.broadcast();

  ObjectDetector? _liveDetector;
  ObjectDetector? _imageDetector;
  StreamSubscription<ObjectDetectorResult>? _liveSubscription;
  Uint8List? _cachedModelBytes;
  bool _disposed = false;

  @override
  Stream<DetectionResult> get results => _resultsController.stream;

  @override
  Future<void> initialize({
    RunningMode runningMode = RunningMode.liveStream,
  }) async {
    if (_disposed) {
      throw StateError('MediaPipeBioSenseLiveDetector has been disposed');
    }
    if (runningMode == RunningMode.liveStream) {
      if (_liveDetector != null) return;
      final detector = await _createDetector(RunningMode.liveStream);
      if (_disposed) {
        await detector.dispose();
        return;
      }
      _liveDetector = detector;
      _liveSubscription = detector.results.listen(
        (result) {
          if (!_disposed && !_resultsController.isClosed) {
            _resultsController.add(mapObjectDetectorResult(result));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!_disposed && !_resultsController.isClosed) {
            _resultsController.addError(error, stackTrace);
          }
        },
      );
      return;
    }

    if (runningMode == RunningMode.image) {
      if (_imageDetector != null) return;
      final detector = await _createDetector(RunningMode.image);
      if (_disposed) {
        await detector.dispose();
        return;
      }
      _imageDetector = detector;
      return;
    }

    throw UnsupportedError('Unsupported runningMode for BioSense: $runningMode');
  }

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {
    final detector = _liveDetector;
    if (detector == null) {
      throw StateError('BioSense live detector not initialized');
    }
    detector.detectAsync(
      image,
      timestampMilliseconds: timestampMilliseconds,
      rotationDegrees: rotationDegrees,
    );
  }

  @override
  Future<DetectionResult> detectFile(
    String imagePath, {
    int rotationDegrees = 0,
  }) async {
    if (_disposed) {
      throw StateError('MediaPipeBioSenseLiveDetector has been disposed');
    }
    if (_imageDetector == null) {
      await initialize(runningMode: RunningMode.image);
    }
    final detector = _imageDetector;
    if (detector == null) {
      throw StateError('BioSense image detector not initialized');
    }
    final result = await detector.detect(
      VisionImage.fromFile(imagePath),
      rotationDegrees: rotationDegrees,
    );
    return mapObjectDetectorResult(result);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _liveSubscription?.cancel();
    _liveSubscription = null;
    await _liveDetector?.dispose();
    _liveDetector = null;
    await _imageDetector?.dispose();
    _imageDetector = null;
    await _resultsController.close();
  }

  Future<ObjectDetector> _createDetector(RunningMode mode) async {
    final bytes = await _loadModelBytes();
    final options = ObjectDetectorOptions(
      modelBytes: bytes,
      runningMode: mode,
      maxResults: maxResults,
      scoreThreshold: scoreThreshold,
    );
    if (_detectorFactory != null) {
      return _detectorFactory(options);
    }
    return ObjectDetector.create(options);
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

  /// Converts a MediaPipe [ObjectDetectorResult] into [DetectionResult].
  static DetectionResult mapObjectDetectorResult(ObjectDetectorResult result) {
    final objects = <DetectedObject>[
      for (final detection in result.detections)
        for (final category in detection.categories)
          DetectedObject(
            label: category.categoryName ?? 'object',
            score: category.score,
            left: detection.boundingBox.left,
            top: detection.boundingBox.top,
            right: detection.boundingBox.right,
            bottom: detection.boundingBox.bottom,
          ),
    ];
    return DetectionResult(
      objects: objects,
      imageWidth: result.imageWidth > 0 ? result.imageWidth : 0,
      imageHeight: result.imageHeight > 0 ? result.imageHeight : 0,
    );
  }

  /// Converts a raw [CameraImage] frame to a [VisionImage] using the shared
  /// `gesturemind` YUV/BGRA pixel conversion helper.
  static VisionImage visionImageFromFrame(CameraImage image) =>
      visionImageFromCameraImage(image);

  /// Computes upright clockwise rotation degrees using the shared
  /// `preview_transform.dart` helper.
  static int computeUprightRotationDegrees({
    required int sensorOrientation,
    required bool isFrontCamera,
    required DeviceOrientation deviceOrientation,
  }) =>
      uprightRotationDegrees(
        sensorOrientation: sensorOrientation,
        isFrontCamera: isFrontCamera,
        deviceOrientation: deviceOrientation,
      );
}
