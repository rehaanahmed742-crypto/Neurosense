import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/accessibility/caregiver_sos_service.dart';
import 'package:neurosense_x/core/accessibility/voice_feedback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppVoice.resetForTest();
  });

  group('AppVoice locale and audio ducking', () {
    test('setLanguage updates languageCode and calls languageOverride for supported locales',
        () async {
      expect(
        AppVoice.supportedTtsLanguages.keys,
        containsAll([
          'en-IN',
          'hi-IN',
          'ta-IN',
          'te-IN',
          'bn-IN',
          'mr-IN',
          'kn-IN',
          'en-US',
        ]),
      );

      final recorded = <String>[];
      AppVoice.languageOverride = (code) async => recorded.add(code);

      await AppVoice.setLanguage('hi-IN');
      expect(AppVoice.languageCode, 'hi-IN');
      expect(recorded, ['hi-IN']);

      await AppVoice.setLanguage('ta-IN');
      expect(AppVoice.languageCode, 'ta-IN');
      expect(recorded, ['hi-IN', 'ta-IN']);
    });

    test('audioDuckingEnabled suppresses announce when duckNonEssential or screen reader is active',
        () async {
      final spoken = <String>[];
      AppVoice.speakerOverride = (text) async => spoken.add(text);
      AppVoice.enabled = true;
      AppVoice.audioDuckingEnabled = true;
      AppVoice.duckNonEssential = true;

      final suppressedDuringMic = await AppVoice.announce('Obstacle ahead');
      expect(suppressedDuringMic, isFalse);
      expect(spoken, isEmpty);

      AppVoice.duckNonEssential = false;
      AppVoice.screenReaderOverride = true;
      final suppressedByReader = await AppVoice.announce('Another alert');
      expect(suppressedByReader, isFalse);
      expect(spoken, isEmpty);

      // Disabling audio ducking allows announcements even while duckNonEssential is true.
      AppVoice.screenReaderOverride = false;
      AppVoice.duckNonEssential = true;
      AppVoice.audioDuckingEnabled = false;
      final allowedWhenOff = await AppVoice.announce('Alert allowed');
      expect(allowedWhenOff, isTrue);
      expect(spoken, ['Alert allowed']);
    });

    test('explicit speakNow still fires even when audio ducking suppresses announce',
        () async {
      final spoken = <String>[];
      var stopped = 0;
      AppVoice.speakerOverride = (text) async => spoken.add(text);
      AppVoice.stopOverride = () async => stopped++;
      AppVoice.enabled = false;
      AppVoice.audioDuckingEnabled = true;
      AppVoice.duckNonEssential = true;
      AppVoice.screenReaderOverride = true;

      await AppVoice.speakNow('Emergency alert');
      expect(stopped, 1);
      expect(spoken, ['Emergency alert']);
    });
  });

  group('CaregiverSosService MethodChannels', () {
    const sosChannel = MethodChannel(CaregiverSosService.sosChannelName);
    const keysChannel = MethodChannel(CaregiverSosService.keysChannelName);

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sosChannel, null);
      messenger.setMockMethodCallHandler(keysChannel, null);
    });

    test('openDialer and openSms invoke MethodChannel safely and ignore blank numbers',
        () async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sosChannel, (call) async {
        calls.add(call);
        return true;
      });

      final service = CaregiverSosService();
      expect(await service.openDialer('   '), isFalse);
      expect(await service.openSms('', 'Need help'), isFalse);
      expect(calls, isEmpty);

      expect(await service.openDialer(' +919876543210 '), isTrue);
      expect(await service.openSms(' +919876543210 ', 'Need help'), isTrue);

      expect(calls, hasLength(2));
      expect(calls[0].method, 'openDialer');
      expect(calls[0].arguments, {'phone': '+919876543210'});
      expect(calls[1].method, 'openSms');
      expect(
        calls[1].arguments,
        {'phone': '+919876543210', 'message': 'Need help'},
      );
    });

    test('listenForVolumeHold invokes callback on native onVolumeHold signal',
        () async {
      final service = CaregiverSosService();
      var holdCount = 0;
      service.listenForVolumeHold(() => holdCount++);

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final data = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onVolumeHold'),
      );
      await messenger.handlePlatformMessage(
        CaregiverSosService.keysChannelName,
        data,
        (_) {},
      );

      expect(holdCount, 1);
    });
  });
}
