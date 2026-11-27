import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_controller.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_screen.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';
import 'package:neurosense_x/shared/widgets/state_view.dart';

class _WidgetFakeDetector implements ObjectDetectorService {
  int initializeCalls = 0;
  int detectCalls = 0;
  Future<DetectionResult> Function(String imagePath)? onDetect;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<DetectionResult> detect(String imagePath) async {
    detectCalls++;
    if (onDetect != null) return onDetect!(imagePath);
    return const DetectionResult(
      objects: [
        DetectedObject(
          label: 'chair',
          score: 0.92,
          left: 100,
          top: 120,
          right: 300,
          bottom: 400,
        ),
      ],
      imageWidth: 1080,
      imageHeight: 1920,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _WidgetFakeCapture implements ImageCapture {
  int initializeCalls = 0;
  int captureCalls = 0;
  Future<void> Function()? onInitialize;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (onInitialize != null) await onInitialize!();
  }

  @override
  Future<String> capture() async {
    captureCalls++;
    return '/tmp/non_existent_widget_test_capture.jpg';
  }

  @override
  Object? get previewController => null;

  @override
  Future<void> dispose() async {}
}

Widget _wrap(MindPictureController controller) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData(splashFactory: InkRipple.splashFactory),
      home: Scaffold(
        body: MindPictureScreen(controller: controller),
      ),
    ),
  );
}

void main() {
  testWidgets('renders CustomPaint bounding-box overlay in aspect-matched frame when detections exist',
      (tester) async {
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: _WidgetFakeCapture(),
    );
    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    final overlayFinder = find.byKey(const ValueKey('mindpicture_detection_overlay'));
    expect(overlayFinder, findsOneWidget);
    expect(tester.widget<CustomPaint>(overlayFinder).painter, isNotNull);

    final aspectRatio = tester.widget<AspectRatio>(
      find.ancestor(of: overlayFinder, matching: find.byType(AspectRatio)),
    );
    expect(aspectRatio.aspectRatio, closeTo(1080 / 1920, 0.0001));
    expect(find.text('chair (0.92)'), findsOneWidget);
    expect(find.text('left side of the image'), findsOneWidget);

    // Honest non-distance wording only; never claim distance measurements.
    final allText = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .join(' ')
        .toLowerCase();
    expect(allText, isNot(contains('meters away')));
    expect(allText, isNot(contains('feet away')));
    expect(allText, isNot(contains('cm away')));
    expect(allText, contains('not distances'));

    controller.dispose();
  });

  testWidgets('shows non-destructive analysing indicator and disables duplicate capture while busy',
      (tester) async {
    final completer = Completer<DetectionResult>();
    final detector = _WidgetFakeDetector()..onDetect = (_) => completer.future;
    final capture = _WidgetFakeCapture();
    final controller = MindPictureController(detector: detector, capture: capture);

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pump();

    expect(find.text('Analysing image...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byType(LoadingState), findsNothing);
    expect(find.text('MindPicture'), findsOneWidget);

    final captureButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Capture and analyse'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(captureButton.onPressed, isNull);

    // Attempting duplicate tap while analyzing does not trigger a second capture.
    await tester.tap(find.text('Capture and analyse'), warnIfMissed: false);
    await tester.pump();
    expect(capture.captureCalls, 1);

    completer.complete(
      const DetectionResult(
        objects: [
          DetectedObject(
            label: 'laptop',
            score: 0.85,
            left: 200,
            top: 100,
            right: 440,
            bottom: 300,
          ),
        ],
        imageWidth: 640,
        imageHeight: 480,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('laptop (0.85)'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('empty detection shows explicit card and keeps Clear and Read result aloud visible',
      (tester) async {
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [],
            imageWidth: 800,
            imageHeight: 600,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: _WidgetFakeCapture(),
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    expect(find.text('No supported objects detected'), findsOneWidget);
    expect(find.byKey(const ValueKey('mindpicture_detection_overlay')), findsNothing);
    expect(find.text('Read result aloud'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);

    final clearButton = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Clear'), matching: find.byType(OutlinedButton)),
    );
    final readButton = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Read result aloud'), matching: find.byType(OutlinedButton)),
    );
    expect(clearButton.onPressed, isNotNull);
    expect(readButton.onPressed, isNotNull);

    await tester.ensureVisible(find.text('Clear'));
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(
      find.text('No detection results yet. Capture an image to see supported objects.'),
      findsOneWidget,
    );

    controller.dispose();
  });

  testWidgets('timeout error shows Retry and retries capture/analysis without re-initializing',
      (tester) async {
    var shouldTimeout = true;
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async {
        if (shouldTimeout) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return const DetectionResult(
          objects: [
            DetectedObject(
              label: 'bottle',
              score: 0.91,
              left: 50,
              top: 50,
              right: 150,
              bottom: 300,
            ),
          ],
          imageWidth: 640,
          imageHeight: 480,
        );
      };
    final capture = _WidgetFakeCapture();
    final controller = MindPictureController(
      detector: detector,
      capture: capture,
      operationTimeout: const Duration(milliseconds: 30),
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.byType(ErrorState), findsOneWidget);
    expect(find.text('Operation timed out. Please try again.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Back to camera'), findsOneWidget);

    shouldTimeout = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(detector.initializeCalls, 1);
    expect(capture.captureCalls, 2);
    expect(find.text('bottle (0.91)'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('permission denial renders PermissionState with grant and settings actions',
      (tester) async {
    final capture = _WidgetFakeCapture()
      ..onInitialize = () async => throw const CameraPermissionException('Camera permission denied');
    final controller = MindPictureController(
      detector: _WidgetFakeDetector(),
      capture: capture,
    );

    await tester.pumpWidget(_wrap(controller));
    await tester.pumpAndSettle();

    expect(find.byType(PermissionState), findsOneWidget);
    expect(find.text('Camera permission needed'), findsOneWidget);
    expect(find.text('Grant permission'), findsOneWidget);
    expect(find.text('Open system settings'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('displays deterministic sceneSummary and Save to VisualMemory persists confirmed observation',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final detector = _WidgetFakeDetector()
      ..onDetect = (_) async => const DetectionResult(
            objects: [
              DetectedObject(
                label: 'chair',
                score: 0.92,
                left: 50,
                top: 100,
                right: 250,
                bottom: 400,
              ),
              DetectedObject(
                label: 'bottle',
                score: 0.84,
                left: 450,
                top: 120,
                right: 550,
                bottom: 320,
              ),
            ],
            imageWidth: 1000,
            imageHeight: 800,
          );
    final controller = MindPictureController(
      detector: detector,
      capture: _WidgetFakeCapture(),
    );
    late WidgetRef capturedRef;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return MindPictureScreen(controller: controller);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Capture and analyse'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mindpicture_scene_summary')), findsOneWidget);
    expect(
      find.text(
        'Detected a chair on the left side of the image and a bottle in the middle of the image.',
      ),
      findsOneWidget,
    );

    final saveButtons = find.text('Save to VisualMemory');
    expect(saveButtons, findsNWidgets(2));
    await tester.ensureVisible(saveButtons.first);
    await tester.tap(saveButtons.first);
    await tester.pumpAndSettle();

    expect(find.text('Saved "chair" to VisualMemory.'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved = await PreferencesObservationStore(prefs).load();
    expect(saved.length, 1);
    expect(saved.single.objectName, 'chair');
    expect(saved.single.relativePosition, 'left side of the image');
    expect(saved.single.confidence, closeTo(0.92, 0.0001));
    expect(saved.single.sourceModule, 'mindpicture');
    expect(saved.single.category, 'Vision');
    expect(saved.single.provenance, 'user_confirmed');

    final events = capturedRef.read(appEventLogProvider);
    expect(events, hasLength(1));
    expect(events.single.eventType, 'observation_saved');
    expect(events.single.sourceModule, 'mindpicture');
    expect(events.single.modelVersion, 'efficientdet-lite0-fp32-v1');
    expect(events.single.userConfirmed, isTrue);

    controller.dispose();
  });
}
