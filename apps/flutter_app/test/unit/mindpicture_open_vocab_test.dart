import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/features/biosense/data/biosense_vision_service.dart';
import 'package:neurosense_x/features/gesturemind/data/isl_prototype_service.dart'
    show encodeFloat16;
import 'package:neurosense_x/features/mindpicture/data/object_detection.dart';
import 'package:neurosense_x/features/mindpicture/data/ocr_text_service.dart';
import 'package:neurosense_x/features/mindpicture/data/open_vocab_vision.dart';
import 'package:neurosense_x/features/mindpicture/domain/visual_assist_analyzers.dart';
import 'package:neurosense_x/features/mindpicture/presentation/mindpicture_controller.dart';
import 'package:neurosense_x/features/safepath/data/obstacle_alert_service.dart';
import 'package:neurosense_x/features/visualmemory/data/observation.dart';
import 'package:neurosense_x/features/visualmemory/data/observation_store.dart';

class _FakeDetector implements ObjectDetectorService {
  int initializeCalls = 0;
  int detectCalls = 0;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<DetectionResult> detect(String imagePath) async {
    detectCalls++;
    return const DetectionResult(
      objects: [
        DetectedObject(
          label: 'chair',
          score: 0.88,
          left: 20,
          top: 30,
          right: 120,
          bottom: 200,
        ),
      ],
      imageWidth: 640,
      imageHeight: 480,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeLiveCapture implements ImageCapture, LiveStreamImageCapture {
  int initializeCalls = 0;
  int captureCalls = 0;
  int startStreamCalls = 0;
  int stopStreamCalls = 0;
  int switchCameraCalls = 0;
  int disposeCalls = 0;
  bool wasStreamingDuringCapture = false;

  void Function(CameraImage image)? _onAvailable;
  bool _isStreaming = false;
  bool _isFront = false;

  @override
  bool get isStreamingImages => _isStreaming;

  @override
  bool get canSwitchCamera => true;

  @override
  bool get isFrontCamera => _isFront;

  @override
  CameraLensDirection get lensDirection =>
      _isFront ? CameraLensDirection.front : CameraLensDirection.back;

  @override
  int get sensorOrientation => _isFront ? 270 : 90;

  @override
  DeviceOrientation get deviceOrientation => DeviceOrientation.portraitUp;

  @override
  Object? get previewController => null;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<void> startImageStream(
      void Function(CameraImage image) onAvailable) async {
    startStreamCalls++;
    _onAvailable = onAvailable;
    _isStreaming = true;
  }

  @override
  Future<void> stopImageStream() async {
    if (_isStreaming) {
      stopStreamCalls++;
    }
    _isStreaming = false;
    _onAvailable = null;
  }

  @override
  Future<void> switchCamera() async {
    switchCameraCalls++;
    _isFront = !_isFront;
  }

  @override
  Future<String> capture() async {
    captureCalls++;
    wasStreamingDuringCapture = _isStreaming;
    return '/tmp/fake_live_capture.jpg';
  }

  void emitFrame(CameraImage image) {
    _onAvailable?.call(image);
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _isStreaming = false;
    _onAvailable = null;
  }
}

class _FakeOpenVocabService implements OpenVocabEmbeddingService {
  int initializeCalls = 0;
  int embedFileCalls = 0;
  int embedYuvCalls = 0;
  int disposeCalls = 0;
  List<double>? nextYuvEmbedding;
  List<double>? nextFileEmbedding;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<List<double>?> embedFile(String imagePath) async {
    embedFileCalls++;
    return nextFileEmbedding;
  }

  @override
  Future<List<double>?> embedYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async {
    embedYuvCalls++;
    return nextYuvEmbedding;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakeLiveDetector implements BioSenseLiveDetector {
  final StreamController<DetectionResult> _controller =
      StreamController<DetectionResult>.broadcast();
  int initializeCalls = 0;
  int detectAsyncCalls = 0;
  int disposeCalls = 0;

  @override
  Stream<DetectionResult> get results => _controller.stream;

  @override
  Future<void> initialize({
    RunningMode runningMode = RunningMode.liveStream,
  }) async {
    initializeCalls++;
  }

  @override
  void detectAsync(
    VisionImage image, {
    required int timestampMilliseconds,
    int rotationDegrees = 0,
  }) {
    detectAsyncCalls++;
  }

  void emitResult(DetectionResult result) {
    _controller.add(result);
  }

  @override
  Future<DetectionResult> detectFile(
    String imagePath, {
    int rotationDegrees = 0,
  }) async =>
      const DetectionResult(objects: [], imageWidth: 0, imageHeight: 0);

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _controller.close();
  }
}

class _FakeTextOcrService implements TextOcrService {
  int initializeCalls = 0;
  int recognizeFileCalls = 0;
  int recognizeYuvCalls = 0;
  int disposeCalls = 0;
  TextOcrResult? nextFileResult;
  TextOcrResult? nextYuvResult;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<TextOcrResult?> recognizeFile(String imagePath) async {
    recognizeFileCalls++;
    return nextFileResult;
  }

  @override
  Future<TextOcrResult?> recognizeYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async {
    recognizeYuvCalls++;
    return nextYuvResult;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakePlane implements Plane {
  _FakePlane(this.bytes, this.bytesPerRow);

  @override
  final Uint8List bytes;
  @override
  final int bytesPerRow;
  @override
  int? get bytesPerPixel => 1;
  @override
  int? get height => null;
  @override
  int? get width => null;
}

class _FakeImageFormat implements ImageFormat {
  _FakeImageFormat(this.group);

  @override
  final ImageFormatGroup group;
  @override
  dynamic get raw => group.name;
}

class _FakeCameraImage implements CameraImage {
  _FakeCameraImage({
    required this.format,
    required this.width,
    required this.height,
    required this.planes,
  });

  @override
  final ImageFormat format;
  @override
  final int width;
  @override
  final int height;
  @override
  final List<Plane> planes;
  @override
  double? get lensAperture => null;
  @override
  int? get sensorExposureTime => null;
  @override
  double? get sensorSensitivity => null;
}

CameraImage _validYuvFrame({int width = 8, int height = 8}) {
  return _FakeCameraImage(
    format: _FakeImageFormat(ImageFormatGroup.yuv420),
    width: width,
    height: height,
    planes: [
      _FakePlane(Uint8List(width * height), width),
      _FakePlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
      _FakePlane(Uint8List((width ~/ 2) * (height ~/ 2)), width ~/ 2),
    ],
  );
}

CameraImage _neutralDarkYuvFrame({int width = 8, int height = 8}) {
  final uvLen = (width ~/ 2) * (height ~/ 2);
  return _FakeCameraImage(
    format: _FakeImageFormat(ImageFormatGroup.yuv420),
    width: width,
    height: height,
    planes: [
      _FakePlane(Uint8List(width * height), width),
      _FakePlane(Uint8List.fromList(List<int>.filled(uvLen, 128)), width ~/ 2),
      _FakePlane(Uint8List.fromList(List<int>.filled(uvLen, 128)), width ~/ 2),
    ],
  );
}

String _buildIndexJson({
  required List<String> labels,
  required List<List<double>> embeddings,
}) {
  final dim = embeddings.first.length;
  final bytes = Uint8List(labels.length * dim * 2);
  var byteIdx = 0;
  for (final row in embeddings) {
    for (final v in row) {
      final bits = encodeFloat16(v);
      bytes[byteIdx++] = bits & 0xFF;
      bytes[byteIdx++] = (bits >> 8) & 0xFF;
    }
  }
  return jsonEncode({
    'labels': labels,
    'embedding_dim': dim,
    'embeddings_f16_b64': base64Encode(bytes),
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppVoice.resetForTest();
  });

  tearDown(() {
    AppVoice.resetForTest();
  });

  group('OpenVocabIndex & PersonalObjectMemoryStore', () {
    test('decodes float16 embeddings, matches keys/goggles, and rejects blank/low similarity',
        () {
      final jsonStr = _buildIndexJson(
        labels: ['keys', 'goggles', 'wallet', 'mug'],
        embeddings: [
          [1.0, 0.0, 0.0, 0.0],
          [0.0, 1.0, 0.0, 0.0],
          [0.0, 0.0, 1.0, 0.0],
          [0.0, 0.0, 0.0, 1.0],
        ],
      );
      final index = OpenVocabIndex.fromJsonString(jsonStr);
      expect(index.labelCount, 4);
      expect(index.embeddingDim, 4);

      final keysMatches = index.match([0.98, 0.12, 0.0, 0.0]);
      expect(keysMatches, isNotEmpty);
      expect(keysMatches.first.label, 'keys');
      expect(keysMatches.first.source, 'open_vocab');
      expect(keysMatches.first.similarity, greaterThan(0.95));
      expect(keysMatches.first.confidence, greaterThan(0.95));

      final gogglesMatches = index.match([0.05, 0.99, 0.0, 0.0]);
      expect(gogglesMatches.first.label, 'goggles');

      // Ambiguous/uniform vector in 4D gives cos = 0.5; test explicit high threshold
      // and orthogonal/negative blank-wall cosine < 0.19 rejection.
      final blankWallIndex = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['keys', 'goggles'],
          embeddings: [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
          ],
        ),
      );
      final blankMatches = blankWallIndex.match([0.0, 0.0, 1.0, 0.0]);
      expect(blankMatches, isEmpty);
    });

    test('loadAsset returns null safely when asset is missing', () async {
      final missing = await OpenVocabIndex.loadAsset(
        assetLoader: (_) async => null,
      );
      expect(missing, isNull);
    });

    test('PersonalObjectMemoryStore persists and prioritizes personal objects >= 0.72',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final store = PreferencesPersonalObjectStore(prefs);
      await store.save([
        const PersonalObjectEntry(
          id: 'p1',
          label: 'My House Keys',
          embedding: [0.0, 0.0, 1.0, 0.0],
        ),
      ]);

      final reloaded = await PreferencesPersonalObjectStore(prefs).load();
      expect(reloaded, hasLength(1));
      expect(reloaded.single.label, 'My House Keys');

      final index = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['wallet', 'keys'],
          embeddings: [
            [0.0, 0.0, 1.0, 0.0],
            [1.0, 0.0, 0.0, 0.0],
          ],
        ),
      );

      // Personal item matches cosine ~0.95 >= 0.72 and takes top priority over 'wallet'.
      final matches = index.match(
        [0.05, 0.0, 0.99, 0.0],
        personalItems: reloaded,
      );
      expect(matches.first.label, 'My House Keys');
      expect(matches.first.source, 'personal');
      expect(matches.first.isPersonal, isTrue);

      // Low similarity (< 0.72) does NOT trigger personal override.
      final nonPersonalMatches = index.match(
        [0.98, 0.0, 0.2, 0.0],
        personalItems: reloaded,
      );
      expect(nonPersonalMatches.first.label, 'keys');
      expect(nonPersonalMatches.first.source, 'open_vocab');
    });

    test('MethodChannelOpenVocabService degrades gracefully when unbundled', () async {
      final service = MethodChannelOpenVocabService(
        channel: const MethodChannel('com.neurosense.neurosense_x/missing_test'),
      );
      await service.initialize();
      expect(service.isAvailable, isFalse);
      expect(await service.embedFile('/tmp/non_existent.jpg'), isNull);
      expect(
        await service.embedYuvFrame(
          _validYuvFrame(),
          rotationDegrees: 90,
          mirror: false,
        ),
        isNull,
      );
      await service.dispose();
    });
  });

  group('MindPictureController 2.0 Live + Open-Vocab', () {
    test(
        'auto-starts live stream without capture, emits YUV open-vocab + COCO boxes, switches camera, teaches item, and debounces autoSpeak',
        () async {
      var now = DateTime(2026, 11, 27, 12, 0, 0);
      final spoken = <String>[];
      AppVoice.enabled = true;
      AppVoice.clock = () => now;
      AppVoice.speakerOverride = (text) async => spoken.add(text);

      final index = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['keys', 'goggles', 'chair'],
          embeddings: [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
            [0.0, 0.0, 1.0, 0.0],
          ],
        ),
      );
      final capture = _FakeLiveCapture();
      final openVocab = _FakeOpenVocabService()
        ..nextYuvEmbedding = [0.99, 0.05, 0.0, 0.0]
        ..nextFileEmbedding = [0.0, 0.99, 0.05, 0.0];
      final liveDetector = _FakeLiveDetector();
      final memoryStore = InMemoryPersonalObjectStore();

      final controller = MindPictureController(
        detector: _FakeDetector(),
        capture: capture,
        openVocab: openVocab,
        vocabIndex: index,
        personalMemory: memoryStore,
        liveDetector: liveDetector,
        clock: () => now,
      );

      await controller.initialize();
      expect(controller.status, MindPictureStatus.ready);
      expect(controller.isLiveStreaming, isTrue);
      expect(controller.autoSpeakEnabled, isTrue);
      expect(capture.captureCalls, 0);
      expect(capture.startStreamCalls, 1);

      // Frame 1 at t=0: triggers both live box detector and MobileCLIP YUV embedding.
      capture.emitFrame(_validYuvFrame(width: 8, height: 8));
      await Future<void>.delayed(Duration.zero);

      expect(liveDetector.detectAsyncCalls, 1);
      expect(openVocab.embedYuvCalls, 1);
      expect(controller.openVocabMatches.first.label, 'keys');
      expect(controller.detections.any((d) => d.label == 'keys'), isTrue);
      expect(spoken, hasLength(1));
      expect(spoken.first, contains('keys'));

      // Frame 2 at t=+100ms: throttled for both COCO (300ms) and MobileCLIP (650ms).
      now = now.add(const Duration(milliseconds: 100));
      capture.emitFrame(_validYuvFrame(width: 8, height: 8));
      await Future<void>.delayed(Duration.zero);
      expect(liveDetector.detectAsyncCalls, 1);
      expect(openVocab.embedYuvCalls, 1);

      // Frame 3 at t=+700ms with goggles: MobileCLIP runs, but auto-speak is
      // suppressed within 3500ms cooldown.
      now = now.add(const Duration(milliseconds: 600));
      openVocab.nextYuvEmbedding = [0.02, 0.99, 0.0, 0.0];
      capture.emitFrame(_validYuvFrame(width: 8, height: 8));
      await Future<void>.delayed(Duration.zero);
      expect(openVocab.embedYuvCalls, 2);
      expect(controller.openVocabMatches.first.label, 'goggles');
      expect(spoken, hasLength(1));

      // Frame 4 after 3500ms cooldown with new label 'goggles' -> speaks again!
      now = now.add(const Duration(milliseconds: 3600));
      openVocab.nextYuvEmbedding = [0.02, 0.99, 0.0, 0.0];
      capture.emitFrame(_validYuvFrame(width: 8, height: 8));
      await Future<void>.delayed(Duration.zero);
      expect(spoken, hasLength(2));
      expect(spoken.last, contains('goggles'));

      // Restore 'keys' embedding for teach-item verification below.
      now = now.add(const Duration(milliseconds: 700));
      openVocab.nextYuvEmbedding = [0.99, 0.05, 0.0, 0.0];
      capture.emitFrame(_validYuvFrame(width: 8, height: 8));
      await Future<void>.delayed(Duration.zero);

      // Live COCO box emission merges with open-vocab matches cleanly.
      liveDetector.emitResult(
        const DetectionResult(
          objects: [
            DetectedObject(
              label: 'chair',
              score: 0.91,
              left: 1,
              top: 1,
              right: 4,
              bottom: 6,
            ),
          ],
          imageWidth: 8,
          imageHeight: 8,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.liveBoxDetections, hasLength(1));
      expect(controller.detections.any((d) => d.label == 'chair'), isTrue);
      expect(controller.detections.any((d) => d.label == 'keys'), isTrue);

      // Teach current object ("My House Keys") -> persisted & prioritized!
      expect(controller.canTeachCurrentObject, isTrue);
      final taught = await controller.teachCurrentObject('My House Keys');
      expect(taught, isTrue);
      expect(controller.personalObjects, hasLength(1));
      expect(controller.openVocabMatches.first.label, 'My House Keys');
      expect(controller.openVocabMatches.first.source, 'personal');
      expect((await memoryStore.load()).single.label, 'My House Keys');

      // Switch camera stops stream, flips lens, and restarts stream cleanly.
      expect(controller.isFrontCamera, isFalse);
      await controller.switchCamera();
      expect(capture.switchCameraCalls, 1);
      expect(controller.isFrontCamera, isTrue);
      expect(controller.isLiveStreaming, isTrue);

      // Capturing still image stops live stream before takePicture(), then clear() resumes live.
      await controller.captureAndAnalyze();
      expect(capture.wasStreamingDuringCapture, isFalse);
      expect(controller.hasCaptured, isTrue);
      expect(controller.isLiveStreaming, isFalse);
      expect(openVocab.embedFileCalls, 1);
      expect(controller.openVocabMatches.first.label, 'goggles');

      controller.clear();
      await Future<void>.delayed(Duration.zero);
      expect(controller.hasCaptured, isFalse);
      expect(controller.isLiveStreaming, isTrue);

      controller.dispose();
    });
  });

  group('Offline Book / Document OCR & Explain Everything', () {
    test('TextOcrResult normalizes multiline blocks and filters noise', () {
      const noiseOnly = TextOcrResult(
        text: ' . - ! ',
        blocks: ['.'],
        inferenceMs: 12,
      );
      expect(noiseOnly.hasReadableText, isFalse);

      const singleChar = TextOcrResult(
        text: 'A',
        blocks: ['A'],
        inferenceMs: 10,
      );
      expect(singleChar.hasReadableText, isFalse);

      const bookPage = TextOcrResult(
        text: 'Chapter One\n\nAccessible\ntechnology.',
        blocks: ['Chapter One', 'Accessible\ntechnology.'],
        inferenceMs: 42,
      );
      expect(bookPage.hasReadableText, isTrue);
      expect(bookPage.cleanSpeechText, 'Chapter One. Accessible technology.');
    });

    test('MethodChannelTextOcrService degrades gracefully when unbundled', () async {
      final service = MethodChannelTextOcrService(
        channel: const MethodChannel('com.neurosense.neurosense_x/missing_ocr_test'),
      );
      await service.initialize();
      expect(service.isAvailable, isFalse);
      expect(await service.recognizeFile('/tmp/page.jpg'), isNull);
      expect(
        await service.recognizeYuvFrame(
          _validYuvFrame(),
          rotationDegrees: 90,
          mirror: false,
        ),
        isNull,
      );
      await service.dispose();
    });

    test(
        'live stream OCR reads book text, auto-speaks with debounce, prioritizes readBookText, and reads text on capture',
        () async {
      var now = DateTime(2026, 11, 27, 14, 0, 0);
      final spoken = <String>[];
      AppVoice.enabled = true;
      AppVoice.clock = () => now;
      AppVoice.speakerOverride = (text) async => spoken.add(text);

      final index = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['book', 'mug'],
          embeddings: [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
          ],
        ),
      );
      final capture = _FakeLiveCapture();
      final openVocab = _FakeOpenVocabService();
      final liveDetector = _FakeLiveDetector();
      final ocrService = _FakeTextOcrService()
        ..nextYuvResult = const TextOcrResult(
          text: 'Chapter One\nAccessible\ntechnology.',
          blocks: ['Chapter One', 'Accessible\ntechnology.'],
          inferenceMs: 38,
        )
        ..nextFileResult = const TextOcrResult(
          text: 'Page Two\nDesign for all.',
          blocks: ['Page Two', 'Design for all.'],
          inferenceMs: 51,
        );

      final controller = MindPictureController(
        detector: _FakeDetector(),
        capture: capture,
        openVocab: openVocab,
        vocabIndex: index,
        personalMemory: InMemoryPersonalObjectStore(),
        liveDetector: liveDetector,
        ocrService: ocrService,
        clock: () => now,
      );

      await controller.initialize();
      expect(ocrService.initializeCalls, 1);
      expect(controller.assistMode, VisionAssistMode.everything);

      // Frame 1 at t=0: OCR captures book text and auto-speaks cleanly.
      capture.emitFrame(_validYuvFrame());
      await Future<void>.delayed(Duration.zero);

      expect(ocrService.recognizeYuvCalls, 1);
      expect(controller.hasReadableText, isTrue);
      expect(controller.latestOcr?.cleanSpeechText, 'Chapter One. Accessible technology.');
      expect(
        controller.sceneSummary(),
        'Reading text: Chapter One. Accessible technology.',
      );
      expect(spoken, ['Reading text: Chapter One. Accessible technology.']);

      // Frame 2 at t=+900ms in `everything` mode: OCR throttled (<1300ms), not called again.
      now = now.add(const Duration(milliseconds: 900));
      capture.emitFrame(_validYuvFrame());
      await Future<void>.delayed(Duration.zero);
      expect(ocrService.recognizeYuvCalls, 1);

      // Switch to `readBookText` mode: faster 850ms cadence and skips COCO/CLIP object calls!
      controller.setAssistMode(VisionAssistMode.readBookText);
      expect(controller.assistMode, VisionAssistMode.readBookText);

      final prevBoxCalls = liveDetector.detectAsyncCalls;
      final prevClipCalls = openVocab.embedYuvCalls;

      // Frame 3 at t=+900ms from Frame 1 (wait: already +900ms since Frame 1, so >= 850ms!):
      // With new text within 3.5s cooldown, OCR runs, updates latestOcr, and debounces speech!
      ocrService.nextYuvResult = const TextOcrResult(
        text: 'Chapter Two\nUniversal access.',
        blocks: ['Chapter Two', 'Universal access.'],
        inferenceMs: 30,
      );
      capture.emitFrame(_validYuvFrame());
      await Future<void>.delayed(Duration.zero);

      expect(ocrService.recognizeYuvCalls, 2);
      expect(liveDetector.detectAsyncCalls, prevBoxCalls);
      expect(openVocab.embedYuvCalls, prevClipCalls);
      expect(controller.latestOcr?.cleanSpeechText, 'Chapter Two. Universal access.');
      expect(spoken, hasLength(1)); // Suppressed by 3500ms cooldown.

      // Advance past 3500ms cooldown -> new page speaks!
      now = now.add(const Duration(milliseconds: 3600));
      ocrService.nextYuvResult = const TextOcrResult(
        text: 'Chapter Three\nClear audio.',
        blocks: ['Chapter Three', 'Clear audio.'],
        inferenceMs: 28,
      );
      capture.emitFrame(_validYuvFrame());
      await Future<void>.delayed(Duration.zero);
      expect(spoken, hasLength(2));
      expect(spoken.last, 'Reading text: Chapter Three. Clear audio.');

      // Switching to `everything` with both objects & text combines explanation cleanly.
      controller.setAssistMode(VisionAssistMode.everything);
      liveDetector.emitResult(
        const DetectionResult(
          objects: [
            DetectedObject(
              label: 'book',
              score: 0.92,
              left: 1,
              top: 1,
              right: 4,
              bottom: 6,
            ),
          ],
          imageWidth: 8,
          imageHeight: 8,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        controller.sceneSummary(),
        'Detected a book in the middle of the image. Visible text: Chapter Three. Clear audio.',
      );
      expect(controller.voiceDescription(), contains('not distances'));
      expect(
        controller.voiceDescription(),
        contains('Visible text: Chapter Three. Clear audio.'),
      );

      // Still capture reads file text via ocrService.recognizeFile.
      await controller.captureAndAnalyze();
      expect(ocrService.recognizeFileCalls, 1);
      expect(controller.hasCaptured, isTrue);
      expect(controller.latestOcr?.cleanSpeechText, 'Page Two. Design for all.');
      expect(
        controller.sceneSummary(),
        'Detected a chair on the left side of the image. Visible text: Page Two. Design for all.',
      );

      // Objects-only mode suppresses OCR display/scanning.
      controller.setAssistMode(VisionAssistMode.objectsOnly);
      expect(controller.hasReadableText, isFalse);
      expect(controller.sceneSummary(), 'Detected a chair on the left side of the image.');

      controller.dispose();
    });
  });

  group('Find-My-Item, Light/Color, OCR Highlights & Advisory Crosswalk', () {
    test(
        'setFindTarget reads VisualMemory fallback note and live open-vocab/box detection triggers directional tone & vibration',
        () async {
      var now = DateTime(2026, 11, 28, 10, 0, 0);
      final spoken = <String>[];
      AppVoice.enabled = true;
      AppVoice.clock = () => now;
      AppVoice.speakerOverride = (text) async => spoken.add(text);

      final obsStore = InMemoryObservationStore();
      await obsStore.save([
        Observation(
          id: 'obs-1',
          objectName: 'House keys',
          relativePosition: 'on the wooden table',
          confidence: 0.91,
          createdAt: now.subtract(const Duration(hours: 2)),
        ),
      ]);

      final alertService = _FakeObstacleAlertService();
      final index = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['house keys', 'goggles'],
          embeddings: [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
          ],
        ),
      );
      final capture = _FakeLiveCapture();
      final openVocab = _FakeOpenVocabService()
        ..nextYuvEmbedding = [0.0, 1.0, 0.0, 0.0];
      final liveDetector = _FakeLiveDetector();

      final controller = MindPictureController(
        detector: _FakeDetector(),
        capture: capture,
        openVocab: openVocab,
        vocabIndex: index,
        personalMemory: InMemoryPersonalObjectStore(),
        liveDetector: liveDetector,
        observationStore: obsStore,
        alertService: alertService,
        clock: () => now,
      );

      await controller.initialize();
      await controller.setFindTarget('House keys');

      expect(controller.findTargetLabel, 'House keys');
      expect(controller.findTargetSpottedNow, isFalse);
      expect(
        controller.findTargetLastSeenNote,
        contains('Last saved in VisualMemory: on the wooden table (2h ago).'),
      );

      // Next live frame matches 'house keys' open-vocab -> directional cue + tone/vibrate!
      now = now.add(const Duration(seconds: 4));
      openVocab.nextYuvEmbedding = [1.0, 0.0, 0.0, 0.0];
      capture.emitFrame(_validYuvFrame());
      await Future<void>.delayed(Duration.zero);

      expect(controller.findTargetSpottedNow, isTrue);
      expect(
        controller.findTargetDirectionCue,
        'House keys spotted in front of camera',
      );
      expect(alertService.vibrateCalls, contains('medium'));
      expect(alertService.toneCalls, contains('medium'));
      expect(spoken.last, 'House keys spotted in front of camera');

      // Boxed detection that rotates into the left third (sensorOrientation=90 -> bottom maps to left).
      now = now.add(const Duration(seconds: 4));
      liveDetector.emitResult(
        const DetectionResult(
          objects: [
            DetectedObject(
              label: 'house keys',
              score: 0.94,
              left: 1,
              top: 6,
              right: 6,
              bottom: 8,
            ),
          ],
          imageWidth: 8,
          imageHeight: 8,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.findTargetDirectionCue, 'House keys spotted on the left');
      controller.dispose();
    });

    test(
        'OcrImportantHighlights surface expiry and price upfront in voiceDescription, while live YUV frames populate light/color and advisory crosswalk',
        () async {
      var now = DateTime(2026, 11, 28, 10, 30, 0);
      final index = OpenVocabIndex.fromJsonString(
        _buildIndexJson(
          labels: ['red traffic light', 'book'],
          embeddings: [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
          ],
        ),
      );
      final capture = _FakeLiveCapture();
      final openVocab = _FakeOpenVocabService()
        ..nextYuvEmbedding = [1.0, 0.0, 0.0, 0.0];
      final ocrService = _FakeTextOcrService()
        ..nextYuvResult = const TextOcrResult(
          text: 'Paracetamol 500 mg\nEXP 08/2028\nMRP ₹500',
          blocks: ['Paracetamol 500 mg', 'EXP 08/2028', 'MRP ₹500'],
          inferenceMs: 22,
        );

      final controller = MindPictureController(
        detector: _FakeDetector(),
        capture: capture,
        openVocab: openVocab,
        vocabIndex: index,
        personalMemory: InMemoryPersonalObjectStore(),
        liveDetector: _FakeLiveDetector(),
        ocrService: ocrService,
        clock: () => now,
      );

      await controller.initialize();
      capture.emitFrame(_neutralDarkYuvFrame());
      await Future<void>.delayed(Duration.zero);

      expect(controller.latestLightAndColor, isNotNull);
      expect(
        controller.latestLightAndColor!.lightCondition,
        LightCondition.veryDark,
      );
      expect(controller.latestOcrHighlights?.hasHighlights, isTrue);
      expect(controller.latestOcrHighlights?.expiryDates, contains('EXP 08/2028'));
      expect(controller.latestOcrHighlights?.pricesAndAmounts, contains('MRP ₹500'));
      expect(controller.latestCrosswalk?.hasSignal, isTrue);
      expect(controller.latestCrosswalk?.state, CrosswalkSignalState.stopRed);

      final spoken = controller.voiceDescription();
      expect(spoken, contains('EXP 08/2028'));
      expect(spoken, contains('₹500'));
      expect(spoken, contains(TrafficSignalAdvisory.defaultDisclaimer));

      controller.dispose();
    });
  });
}

class _FakeObstacleAlertService implements ObstacleAlertService {
  final List<String> vibrateCalls = [];
  final List<String> toneCalls = [];

  @override
  Future<void> vibrate(String urgency) async => vibrateCalls.add(urgency);

  @override
  Future<void> playTone(String urgency) async => toneCalls.add(urgency);

  @override
  Future<void> dispose() async {}
}
