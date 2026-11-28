import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:permission_handler/permission_handler.dart';

/// A detected object. Position fields are image-relative, NOT distance.
class DetectedObject {
  const DetectedObject({
    required this.label,
    required this.score,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String label;
  final double score;
  final int left;
  final int top;
  final int right;
  final int bottom;

  /// Coarse horizontal position of the bounding box inside the image.
  /// This is an inference from the 2D box, never a real-world distance.
  String horizontalPosition(int imageWidth) {
    if (imageWidth <= 0) return 'unknown';
    final centre = (left + right) / 2;
    if (centre < imageWidth / 3) return 'left side of the image';
    if (centre > imageWidth * 2 / 3) return 'right side of the image';
    return 'middle of the image';
  }
}

/// Output of a single object-detection pass together with the decoded image size.
class DetectionResult {
  const DetectionResult({
    required this.objects,
    required this.imageWidth,
    required this.imageHeight,
  });

  final List<DetectedObject> objects;
  final int imageWidth;
  final int imageHeight;
}

/// Thrown when camera permission is denied by the user or operating system.
class CameraPermissionException implements Exception {
  const CameraPermissionException([this.message = 'Camera permission denied']);

  final String message;

  @override
  String toString() => message;
}

abstract class ObjectDetectorService {
  Future<void> initialize();
  Future<DetectionResult> detect(String imagePath);
  Future<void> dispose();
}

class MediaPipeObjectDetectorService implements ObjectDetectorService {
  ObjectDetector? _detector;

  @override
  Future<void> initialize() async {
    if (_detector != null) return;
    final asset = await rootBundle.load('assets/models/object_detector.tflite');
    final bytes = asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
    _detector = await ObjectDetector.create(
      ObjectDetectorOptions(
        modelBytes: bytes,
        maxResults: 10,
        scoreThreshold: 0.3,
      ),
    );
  }

  @override
  Future<DetectionResult> detect(String imagePath) async {
    final detector = _detector;
    if (detector == null) throw StateError('object detector not initialized');
    final result = await detector.detect(VisionImage.fromFile(imagePath));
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

  @override
  Future<void> dispose() async {
    await _detector?.dispose();
    _detector = null;
  }
}

abstract class ImageCapture {
  Future<void> initialize();
  Future<String> capture();
  Object? get previewController;
  Future<void> dispose();
}

/// Optional live camera streaming + front/back switching extension of
/// [ImageCapture]. Kept separate so existing test doubles of [ImageCapture]
/// stay 100% backwards compatible.
abstract class LiveStreamImageCapture {
  bool get isStreamingImages;
  bool get canSwitchCamera;
  bool get isFrontCamera;
  CameraLensDirection get lensDirection;
  int get sensorOrientation;
  DeviceOrientation get deviceOrientation;
  Future<void> startImageStream(void Function(CameraImage image) onAvailable);
  Future<void> stopImageStream();
  Future<void> switchCamera();
}

class CameraImageCapture implements ImageCapture, LiveStreamImageCapture {
  CameraController? _camera;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  bool _hasFrontCamera = false;
  bool _hasBackCamera = false;

  @override
  Object? get previewController => _camera;

  @override
  bool get isStreamingImages => _camera?.value.isStreamingImages ?? false;

  @override
  bool get canSwitchCamera =>
      _cameras.length > 1 && (_hasFrontCamera && _hasBackCamera || _cameras.length > 1);

  @override
  bool get isFrontCamera => lensDirection == CameraLensDirection.front;

  @override
  CameraLensDirection get lensDirection =>
      _camera?.description.lensDirection ??
      (_cameras.isNotEmpty ? _cameras[_cameraIndex].lensDirection : CameraLensDirection.back);

  @override
  int get sensorOrientation =>
      _camera?.description.sensorOrientation ??
      (_cameras.isNotEmpty ? _cameras[_cameraIndex].sensorOrientation : 0);

  @override
  DeviceOrientation get deviceOrientation =>
      _camera?.value.deviceOrientation ?? DeviceOrientation.portraitUp;

  ImageFormatGroup get _streamFormatGroup =>
      defaultTargetPlatform == TargetPlatform.android
          ? ImageFormatGroup.yuv420
          : ImageFormatGroup.bgra8888;

  @override
  Future<void> initialize() async {
    if (_camera != null && _camera!.value.isInitialized) return;
    if (!(await Permission.camera.request()).isGranted) {
      throw const CameraPermissionException('Camera permission denied');
    }
    final cameras = await availableCameras();
    if (cameras.isEmpty) throw StateError('No camera available');
    _cameras = List<CameraDescription>.unmodifiable(cameras);
    _hasFrontCamera = _cameras.any((c) => c.lensDirection == CameraLensDirection.front);
    _hasBackCamera = _cameras.any((c) => c.lensDirection == CameraLensDirection.back);
    final backIndex = _cameras.indexWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
    );
    _cameraIndex = backIndex >= 0 ? backIndex : 0;
    await _openSelectedCamera();
  }

  Future<void> _openSelectedCamera() async {
    final description = _cameras[_cameraIndex];
    final controller = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: _streamFormatGroup,
    );
    try {
      await controller.initialize();
    } catch (_) {
      try {
        await controller.dispose();
      } catch (_) {
        // Best-effort cleanup if camera initialization failed.
      }
      rethrow;
    }
    _camera = controller;
  }

  @override
  Future<void> startImageStream(void Function(CameraImage image) onAvailable) async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) {
      throw StateError('Camera not initialized');
    }
    if (camera.value.isStreamingImages) {
      await stopImageStream();
    }
    await camera.startImageStream(onAvailable);
  }

  @override
  Future<void> stopImageStream() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) return;
    if (!camera.value.isStreamingImages) return;
    try {
      await camera.stopImageStream();
    } catch (_) {
      // Best-effort stream stop; camera may already be stopping.
    }
  }

  @override
  Future<void> switchCamera() async {
    if (!canSwitchCamera) return;
    await stopImageStream();
    final old = _camera;
    _camera = null;
    try {
      await old?.dispose();
    } catch (_) {
      // Best-effort disposal before opening next lens.
    }
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    await _openSelectedCamera();
  }

  @override
  Future<String> capture() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) {
      throw StateError('Camera not initialized');
    }
    if (camera.value.isStreamingImages) {
      await stopImageStream();
    }
    final file = await camera.takePicture();
    return file.path;
  }

  @override
  Future<void> dispose() async {
    final camera = _camera;
    if (camera != null && camera.value.isInitialized && camera.value.isStreamingImages) {
      try {
        await camera.stopImageStream();
      } catch (_) {
        // Best-effort stream stop during disposal.
      }
    }
    _camera = null;
    await camera?.dispose();
  }
}
