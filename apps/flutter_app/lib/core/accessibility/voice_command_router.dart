import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../features/farm/domain/farm_models.dart';
import '../../features/sharedcontext/data/speech_service.dart';
import '../routing/app_router.dart';
import 'feedback.dart';
import 'voice_feedback.dart';

/// Supported module destinations reachable via hands-free voice command.
enum VoiceCommandDestination {
  vision,
  safePath,
  gestureMind,
  sharedContext,
  bioSense,
  visualMemory,
  dashboard,
  settings,
  farm,
}

/// Action to run after navigation, e.g. from "read this book".
enum SafePathAction { none, wake, scan, describe, readBook }

/// Matched navigation command parsed from a live speech transcript.
class VoiceCommandMatch {
  const VoiceCommandMatch({
    required this.destination,
    required this.route,
    required this.spokenConfirmation,
    this.activateSafePath = false,
    this.action = SafePathAction.none,
    this.farmAction,
  });

  final VoiceCommandDestination destination;
  final String route;
  final String spokenConfirmation;
  final bool activateSafePath;
  final SafePathAction action;
  final FarmVoiceAction? farmAction;
}

bool _matchesKeyword(String normalized, String keyword) {
  if (keyword.contains(' ')) {
    return normalized.contains(keyword);
  }
  return RegExp(r'\b' + RegExp.escape(keyword) + r'\b').hasMatch(normalized);
}

/// Parses a speech transcript into a supported NeuroSense X destination, or `null`
/// when the transcript does not clearly name any module command.
VoiceCommandMatch? parseVoiceNavigationCommand(String transcript) {
  final normalized = transcript
      .toLowerCase()
      .trim()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (normalized.isEmpty) return null;

  // Wake / action phrases. They deliberately come first so that a spoken
  // command after a shake wakes the assistant instead of just navigating.
  const wakeKeywords = [
    'wake up',
    'assistant wake up',
    'hey assistant',
    'ok assistant',
  ];
  for (final kw in wakeKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.safePath,
        route: AppRoutes.safePath,
        spokenConfirmation: 'Assistant awake. Say a command.',
        activateSafePath: true,
        action: SafePathAction.wake,
      );
    }
  }
  const readKeywords = [
    'i want to read book',
    'i want to read a book',
    'i want to read the book',
    'read book',
    'read this book',
    'read the book',
    'read book for me',
    'book reader',
    'read what is written',
    'read everything',
  ];
  for (final kw in readKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.vision,
        route: AppRoutes.mindPicture,
        spokenConfirmation: 'Opening book reader',
        action: SafePathAction.readBook,
      );
    }
  }
  const surroundingsKeywords = [
    'surrounding things around me',
    'what is around me',
    'what is around',
    'describe everything around me',
    'surroundings',
  ];
  for (final kw in surroundingsKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.vision,
        route: AppRoutes.mindPicture,
        spokenConfirmation: 'Vision opened — describing surroundings',
        action: SafePathAction.describe,
      );
    }
  }
  const dangerKeywords = [
    'danger ahead',
    'check for danger',
    'analyze surroundings',
    'describe surroundings',
  ];
  for (final kw in dangerKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.safePath,
        route: AppRoutes.safePath,
        spokenConfirmation: 'Checking surroundings',
        activateSafePath: true,
        action: SafePathAction.describe,
      );
    }
  }

  const safePathKeywords = [
    'safe path',
    'safepath',
    'obstacle',
    'obstacles',
    'depth',
    'walk',
  ];
  for (final kw in safePathKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.safePath,
        route: AppRoutes.safePath,
        spokenConfirmation: 'SafePath activated',
        activateSafePath: true,
      );
    }
  }

  const visionKeywords = [
    'mind picture',
    'mindpicture',
    'what is around',
    'vision',
    'camera',
    'describe',
  ];
  for (final kw in visionKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.vision,
        route: AppRoutes.mindPicture,
        spokenConfirmation: 'Vision opened',
      );
    }
  }

  const gestureKeywords = ['gesturemind', 'gesture', 'sign', 'isl', 'asl'];
  for (final kw in gestureKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.gestureMind,
        route: AppRoutes.gestureMind,
        spokenConfirmation: 'GestureMind opened',
      );
    }
  }

  const sharedKeywords = ['sharedcontext', 'shared', 'conversation', 'speak'];
  for (final kw in sharedKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.sharedContext,
        route: AppRoutes.sharedContext,
        spokenConfirmation: 'SharedContext opened',
      );
    }
  }

  const bioKeywords = ['biosense', 'bio', 'sound', 'posture'];
  for (final kw in bioKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.bioSense,
        route: AppRoutes.bioSense,
        spokenConfirmation: 'BioSense opened',
      );
    }
  }

  const memoryKeywords = ['visual memory', 'memory'];
  for (final kw in memoryKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.visualMemory,
        route: AppRoutes.visualMemory,
        spokenConfirmation: 'VisualMemory opened',
      );
    }
  }

  const dashboardKeywords = ['dashboard', 'home'];
  for (final kw in dashboardKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.dashboard,
        route: AppRoutes.dashboard,
        spokenConfirmation: 'Dashboard opened',
      );
    }
  }

  if (_matchesKeyword(normalized, 'settings')) {
    return const VoiceCommandMatch(
      destination: VoiceCommandDestination.settings,
      route: AppRoutes.settings,
      spokenConfirmation: 'Settings opened',
    );
  }


  // Farm Manager voice actions.
  const farmCountKeywords = <String, FarmVoiceAction>{
    'count sheep': FarmVoiceAction.countSheep,
    'count the sheep': FarmVoiceAction.countSheep,
    'count hens': FarmVoiceAction.countHens,
    'count the hens': FarmVoiceAction.countHens,
    'count chickens': FarmVoiceAction.countHens,
    'count cows': FarmVoiceAction.countCows,
    'count the cows': FarmVoiceAction.countCows,
    'count cattle': FarmVoiceAction.countCows,
    'count people': FarmVoiceAction.countPeople,
    'count the people': FarmVoiceAction.countPeople,
    'save farm count': FarmVoiceAction.saveCount,
    'save the count': FarmVoiceAction.saveCount,
    'save count': FarmVoiceAction.saveCount,
    'show last count': FarmVoiceAction.showLastCount,
    'last farm count': FarmVoiceAction.showLastCount,
    'show last farm count': FarmVoiceAction.showLastCount,
    'add sheep': FarmVoiceAction.addSheep,
    'add a sheep': FarmVoiceAction.addSheep,
    'add cow': FarmVoiceAction.addCow,
    'add a cow': FarmVoiceAction.addCow,
    'add hen': FarmVoiceAction.addHen,
    'add a hen': FarmVoiceAction.addHen,
    'add person': FarmVoiceAction.addPerson,
    'remove sheep': FarmVoiceAction.removeSheep,
    'remove cow': FarmVoiceAction.removeCow,
    'remove hen': FarmVoiceAction.removeHen,
    'remove person': FarmVoiceAction.removePerson,
    'show alerts': FarmVoiceAction.showAlerts,
    'show farm alerts': FarmVoiceAction.showAlerts,
    'export csv': FarmVoiceAction.exportCsv,
    'export farm csv': FarmVoiceAction.exportCsv,
    'new farm': FarmVoiceAction.newFarm,
  };
  for (final entry in farmCountKeywords.entries) {
    if (_matchesKeyword(normalized, entry.key)) {
      return VoiceCommandMatch(
        destination: VoiceCommandDestination.farm,
        route: AppRoutes.farm,
        spokenConfirmation: _farmVoiceConfirmation(entry.value),
        farmAction: entry.value,
      );
    }
  }
  const farmOpenKeywords = ['farm manager', 'farm counts', 'livestock', 'farm'];
  for (final kw in farmOpenKeywords) {
    if (_matchesKeyword(normalized, kw)) {
      return const VoiceCommandMatch(
        destination: VoiceCommandDestination.farm,
        route: AppRoutes.farm,
        spokenConfirmation: 'Farm Manager opened',
      );
    }
  }

  return null;
}


String _farmVoiceConfirmation(FarmVoiceAction action) {
  return switch (action) {
    FarmVoiceAction.countSheep => 'Counting sheep',
    FarmVoiceAction.countCows => 'Counting cows',
    FarmVoiceAction.countHens => 'Counting hens',
    FarmVoiceAction.countPeople => 'Counting people',
    FarmVoiceAction.addSheep => 'Adding sheep',
    FarmVoiceAction.addCow => 'Adding cow',
    FarmVoiceAction.addHen => 'Adding hen',
    FarmVoiceAction.addPerson => 'Adding person',
    FarmVoiceAction.removeSheep => 'Removing sheep',
    FarmVoiceAction.removeCow => 'Removing cow',
    FarmVoiceAction.removeHen => 'Removing hen',
    FarmVoiceAction.removePerson => 'Removing person',
    FarmVoiceAction.saveCount => 'Saving farm count',
    FarmVoiceAction.showLastCount => 'Showing last count',
    FarmVoiceAction.showAlerts => 'Showing alerts',
    FarmVoiceAction.exportCsv => 'Exporting CSV',
    FarmVoiceAction.newFarm => 'New farm',
  };
}

/// Global direct-microphone voice command controller for blind-assist routing.
class VoiceCommandController extends ChangeNotifier {
  VoiceCommandController({
    SpeechRecognizer? recognizer,
    Future<bool> Function()? microphonePermission,
    this.onCommandMatched,
    Duration listenTimeout = const Duration(seconds: 7),
  })  : _recognizer = recognizer ?? PluginSpeechRecognizer(),
        _microphonePermission =
            microphonePermission ?? _defaultMicrophonePermission,
        _listenTimeout = listenTimeout;

  final SpeechRecognizer _recognizer;
  final Future<bool> Function() _microphonePermission;
  final Duration _listenTimeout;
  void Function(VoiceCommandMatch match)? onCommandMatched;

  bool isListening = false;
  String transcript = '';
  String? errorMessage;
  VoiceCommandMatch? lastMatch;

  bool _initialized = false;
  bool _disposed = false;
  Timer? _timeoutTimer;
  StreamSubscription<SpeechEvent>? _resultSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<String>? _statusSub;

  static Future<bool> _defaultMicrophonePermission() async {
    try {
      final status = await Permission.microphone.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<void> listenOnce() async {
    if (_disposed) return;
    if (isListening) {
      await stopListening();
      return;
    }

    errorMessage = null;
    transcript = '';
    notifyListeners();

    final granted = await _microphonePermission();
    if (_disposed) return;
    if (!granted) {
      errorMessage = 'Microphone permission is required for voice commands.';
      notifyListeners();
      unawaited(AppVoice.speakNow(errorMessage!));
      return;
    }

    if (!_initialized) {
      var ok = false;
      try {
        ok = await _recognizer.initialize();
      } catch (_) {
        ok = false;
      }
      if (_disposed) return;
      if (!ok) {
        errorMessage = 'Speech recognition is unavailable on this device.';
        notifyListeners();
        unawaited(AppVoice.speakNow(errorMessage!));
        return;
      }
      _initialized = true;
      _resultSub = _recognizer.results.listen(_onSpeechResult);
      _errorSub = _recognizer.errors.listen((err) {
        if (_disposed || !isListening) return;
        errorMessage = err;
        unawaited(stopListening());
      });
      _statusSub = _recognizer.statuses.listen((status) {
        if (_disposed || !isListening) return;
        if (status == 'done' || status == 'notListening') {
          unawaited(stopListening());
        }
      });
    }

    isListening = true;
    notifyListeners();
    AppFeedback.medium();
    unawaited(AppVoice.speakNow(
      'Assistant awake. Say Vision, SafePath, GestureMind, or read book.',
    ));

    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(_listenTimeout, () {
      if (!_disposed && isListening) {
        unawaited(stopListening());
      }
    });

    try {
      await _recognizer.start();
    } catch (error) {
      if (_disposed) return;
      _timeoutTimer?.cancel();
      _timeoutTimer = null;
      isListening = false;
      errorMessage = 'Could not start voice command listener: $error';
      notifyListeners();
    }
  }

  void _onSpeechResult(SpeechEvent event) {
    if (_disposed || !isListening) return;
    transcript = event.text;
    final match = parseVoiceNavigationCommand(event.text);
    if (match != null) {
      lastMatch = match;
      unawaited(_completeMatch(match));
      return;
    }
    if (event.finalResult) {
      if (transcript.trim().isNotEmpty) {
        errorMessage = 'Command not recognized. Say Vision or SafePath.';
      }
      unawaited(stopListening());
      return;
    }
    notifyListeners();
  }

  Future<void> _completeMatch(VoiceCommandMatch match) async {
    await stopListening();
    if (_disposed) return;
    AppFeedback.medium();
    unawaited(AppVoice.speakNow(match.spokenConfirmation));
    onCommandMatched?.call(match);
  }

  Future<void> stopListening() async {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    final wasListening = isListening;
    isListening = false;
    if (wasListening) {
      try {
        await _recognizer.stop();
      } catch (_) {
        // Best-effort speech recognizer stop.
      }
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    unawaited(_resultSub?.cancel());
    unawaited(_errorSub?.cancel());
    unawaited(_statusSub?.cancel());
    unawaited(_recognizer.dispose());
    super.dispose();
  }
}
