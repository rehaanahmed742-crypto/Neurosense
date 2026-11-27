import 'package:camera/camera.dart';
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

abstract class ObjectDetectorService {
  Future<void> initialize();
  Future<List<DetectedObject>> detect(String imagePath);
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
  Future<List<DetectedObject>> detect(String imagePath) async {
    final detector = _detector;
    if (detector == null) throw StateError('object detector not initialized');
    final result = await detector.detect(VisionImage.fromFile(imagePath));
    return [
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

class CameraImageCapture implements ImageCapture {
  CameraController? _camera;

  @override
  Object? get previewController => _camera;

  @override
  Future<void> initialize() async {
    if (_camera != null && _camera!.value.isInitialized) return;
    if (!(await Permission.camera.request()).isGranted) {
      throw StateError('Camera permission denied');
    }
    final cameras = await availableCameras();
    if (cameras.isEmpty) throw StateError('No camera available');
    final back = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    _camera = CameraController(
      back,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    await _camera!.initialize();
  }

  @override
  Future<String> capture() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) {
      throw StateError('Camera not initialized');
    }
    final file = await camera.takePicture();
    return file.path;
  }

  @override
  Future<void> dispose() async {
    await _camera?.dispose();
    _camera = null;
  }
}
