import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/core/accessibility/voice_command_router.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';
import 'package:neurosense_x/core/routing/app_router.dart';
import 'package:neurosense_x/features/sharedcontext/data/speech_service.dart';

class FakeSpeechRecognizer implements SpeechRecognizer {
  final _results = StreamController<SpeechEvent>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();

  bool available = true;
  bool permissionGranted = true;
  int initializeCalls = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  Future<bool> initialize() async {
    initializeCalls++;
    return available;
  }

  @override
  bool get isAvailable => available;

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Stream<SpeechEvent> get results => _results.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Stream<String> get statuses => _statuses.stream;

  @override
  Future<void> start() async {
    startCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  void emitResult(String text, {bool finalResult = false}) {
    _results.add(SpeechEvent(text: text, finalResult: finalResult));
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _results.close();
    await _errors.close();
    await _statuses.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppVoice.resetForTest();
  });

  tearDown(() {
    AppVoice.resetForTest();
  });

  test('parseVoiceNavigationCommand maps supported blind-assist and module phrases', () {
    final vision = parseVoiceNavigationCommand('Please open Vision now');
    expect(vision, isNotNull);
    expect(vision!.destination, VoiceCommandDestination.vision);
    expect(vision.route, AppRoutes.mindPicture);
    expect(vision.activateSafePath, isFalse);

    final safePath = parseVoiceNavigationCommand('safepath');
    expect(safePath, isNotNull);
    expect(safePath!.destination, VoiceCommandDestination.safePath);
    expect(safePath.route, AppRoutes.safePath);
    expect(safePath.activateSafePath, isTrue);

    final obstacle = parseVoiceNavigationCommand('open obstacle monitor');
    expect(obstacle, isNotNull);
    expect(obstacle!.destination, VoiceCommandDestination.safePath);
    expect(obstacle.route, AppRoutes.safePath);
    expect(obstacle.activateSafePath, isTrue);

    final gesture = parseVoiceNavigationCommand('switch to gesture');
    expect(gesture, isNotNull);
    expect(gesture!.destination, VoiceCommandDestination.gestureMind);
    expect(gesture.route, AppRoutes.gestureMind);

    final wake = parseVoiceNavigationCommand('assistant wake up');
    expect(wake, isNotNull);
    expect(wake!.action, SafePathAction.wake);
    expect(wake.route, AppRoutes.safePath);

    final surroundings = parseVoiceNavigationCommand('surrounding things around me');
    expect(surroundings, isNotNull);
    expect(surroundings!.action, SafePathAction.describe);
    expect(surroundings.destination, VoiceCommandDestination.vision);

    final book = parseVoiceNavigationCommand('i want to read book');
    expect(book, isNotNull);
    expect(book!.action, SafePathAction.readBook);
    expect(book.destination, VoiceCommandDestination.vision);
    expect(book.route, AppRoutes.mindPicture);

    final book2 = parseVoiceNavigationCommand('read this book');
    expect(book2, isNotNull);
    expect(book2!.action, SafePathAction.readBook);
    expect(book2.route, AppRoutes.mindPicture);

    expect(parseVoiceNavigationCommand('hello how are you today'), isNull);
    expect(parseVoiceNavigationCommand('   '), isNull);
  });

  test('VoiceCommandController reports denied microphone permission without starting recognizer', () async {
    final recognizer = FakeSpeechRecognizer();
    final spoken = <String>[];
    AppVoice.stopOverride = () async {};
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    final matches = <VoiceCommandMatch>[];

    final controller = VoiceCommandController(
      recognizer: recognizer,
      microphonePermission: () async => false,
      onCommandMatched: matches.add,
    );

    await controller.listenOnce();
    await Future<void>.delayed(Duration.zero);
    expect(controller.isListening, isFalse);
    expect(controller.errorMessage, contains('Microphone permission'));
    expect(recognizer.initializeCalls, 0);
    expect(recognizer.startCalls, 0);
    expect(matches, isEmpty);
    expect(spoken, contains('Microphone permission is required for voice commands.'));

    controller.dispose();
  });

  test('VoiceCommandController routes to /mindpicture and /safepath when commands are spoken', () async {
    final recognizer = FakeSpeechRecognizer();
    final spoken = <String>[];
    AppVoice.stopOverride = () async {};
    AppVoice.speakerOverride = (text) async => spoken.add(text);
    final matches = <VoiceCommandMatch>[];

    final controller = VoiceCommandController(
      recognizer: recognizer,
      microphonePermission: () async => true,
      onCommandMatched: matches.add,
    );

    await controller.listenOnce();
    expect(controller.isListening, isTrue);
    expect(recognizer.startCalls, 1);

    recognizer.emitResult('vision', finalResult: false);
    await Future<void>.delayed(Duration.zero);

    expect(controller.isListening, isFalse);
    expect(recognizer.stopCalls, greaterThanOrEqualTo(1));
    expect(matches, hasLength(1));
    expect(matches.last.route, AppRoutes.mindPicture);
    expect(spoken, contains('Vision opened'));

    await controller.listenOnce();
    expect(controller.isListening, isTrue);

    recognizer.emitResult('open safepath', finalResult: true);
    await Future<void>.delayed(Duration.zero);

    expect(controller.isListening, isFalse);
    expect(matches, hasLength(2));
    expect(matches.last.route, AppRoutes.safePath);
    expect(matches.last.activateSafePath, isTrue);
    expect(spoken, contains('SafePath activated'));

    controller.dispose();
  });
}
