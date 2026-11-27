import 'package:flutter/foundation.dart';

import '../data/object_detection.dart';

enum MindPictureStatus { idle, initializing, ready, analyzing, result, error, unsupported }

class MindPictureController extends ChangeNotifier {
  MindPictureController({
    ObjectDetectorService? detector,
    ImageCapture? capture,
    this.imageWidth = 640,
  })  : _detector = detector ?? MediaPipeObjectDetectorService(),
        _capture = capture ?? CameraImageCapture();

  final ObjectDetectorService _detector;
  final ImageCapture _capture;

  /// Actual pixel width of the captured image, used only for coarse
  /// left/middle/right position descriptions.
  int imageWidth;

  MindPictureStatus status = MindPictureStatus.idle;
  String? errorMessage;
  String? imagePath;
  List<DetectedObject> detections = const [];

  Object? get previewController => _capture.previewController;
  bool get hasResult => detections.isNotEmpty;

  Future<void> initialize() async {
    status = MindPictureStatus.initializing;
    errorMessage = null;
    notifyListeners();
    try {
      await _detector.initialize();
      await _capture.initialize();
      status = MindPictureStatus.ready;
    } catch (error) {
      status = MindPictureStatus.error;
      errorMessage = '$error';
    }
    notifyListeners();
  }

  Future<void> captureAndAnalyze() async {
    if (status != MindPictureStatus.ready && status != MindPictureStatus.result) return;
    status = MindPictureStatus.analyzing;
    errorMessage = null;
    notifyListeners();
    try {
      final path = await _capture.capture();
      final objects = await _detector.detect(path);
      imagePath = path;
      detections = objects;
      status = MindPictureStatus.result;
    } catch (error) {
      status = MindPictureStatus.error;
      errorMessage = 'Could not analyse the image: $error';
    }
    notifyListeners();
  }

  void clear() {
    imagePath = null;
    detections = const [];
    status = MindPictureStatus.ready;
    errorMessage = null;
    notifyListeners();
  }

  String voiceDescription() {
    if (detections.isEmpty) return 'No objects were detected.';
    final names = <String>[
      for (final object in detections.take(5))
        '${object.label}, ${(object.score * 100).toStringAsFixed(0)} percent, '
        '${object.horizontalPosition(imageWidth)}',
    ];
    return 'Detected: ${names.join('; ')}. Positions are approximate image positions, '
        'not distances.';
  }

  @override
  void dispose() {
    _detector.dispose();
    _capture.dispose();
    super.dispose();
  }
}
