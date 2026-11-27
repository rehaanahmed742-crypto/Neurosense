import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_controller.dart';

class FakeDetector implements ObjectDetectorService {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<DetectedObject>> detect(String imagePath) async => [
        const DetectedObject(
          label: 'chair',
          score: 0.87,
          left: 10,
          top: 20,
          right: 100,
          bottom: 100,
        ),
      ];

  @override
  Future<void> dispose() async {}
}

class FakeCapture implements ImageCapture {
  @override
  Future<void> initialize() async {}

  @override
  Future<String> capture() async => '/tmp/fake.jpg';

  @override
  Object? get previewController => null;

  @override
  Future<void> dispose() async {}
}

void main() {
  test('captures an image and reports real detector output with honest position wording', () async {
    final controller = MindPictureController(
      detector: FakeDetector(),
      capture: FakeCapture(),
      imageWidth: 300,
    );
    await controller.initialize();
    expect(controller.status, MindPictureStatus.ready);

    await controller.captureAndAnalyze();
    expect(controller.status, MindPictureStatus.result);
    expect(controller.detections.single.label, 'chair');
    expect(controller.voiceDescription(), contains('chair'));
    expect(controller.voiceDescription(), contains('not distances'));
    expect(
      controller.detections.single.horizontalPosition(300),
      'left side of the image',
    );

    controller.clear();
    expect(controller.hasResult, isFalse);
    controller.dispose();
  });

  test('detected object separates label from approximate position', () {
    const object = DetectedObject(
      label: 'bottle',
      score: 0.9,
      left: 200,
      top: 0,
      right: 290,
      bottom: 80,
    );
    expect(object.label, 'bottle');
    expect(object.horizontalPosition(300), 'right side of the image');
    expect(object.horizontalPosition(0), 'unknown');
  });
}
