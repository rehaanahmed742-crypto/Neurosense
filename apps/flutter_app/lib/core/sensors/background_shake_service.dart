import 'package:flutter/services.dart';

/// Controls the opt-in Android foreground service from Flutter settings.
class BackgroundShakeService {
  BackgroundShakeService([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('com.neurosense.neurosense_x/shake');

  final MethodChannel _channel;

  Future<bool> start() async {
    final result = await _channel.invokeMethod<bool>('startService');
    return result ?? false;
  }

  Future<bool> stop() async {
    final result = await _channel.invokeMethod<bool>('stopService');
    return result ?? false;
  }

  void onShake(void Function() handler) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shakeDetected') handler();
    });
  }
}
