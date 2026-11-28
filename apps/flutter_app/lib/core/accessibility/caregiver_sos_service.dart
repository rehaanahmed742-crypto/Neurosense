import 'package:flutter/services.dart';

/// Client for Android native hardware Volume-button hold triggers and
/// Caregiver SOS / ICE dialer + SMS launcher (strictly OS-mediated, no silent calls).
class CaregiverSosService {
  CaregiverSosService({
    MethodChannel? sosChannel,
    MethodChannel? hardwareKeysChannel,
  })  : _sosChannel = sosChannel ?? const MethodChannel(sosChannelName),
        _keysChannel = hardwareKeysChannel ?? const MethodChannel(keysChannelName);

  static const String sosChannelName = 'com.neurosense.neurosense_x/caregiver_sos';
  static const String keysChannelName = 'com.neurosense.neurosense_x/hardware_keys';

  final MethodChannel _sosChannel;
  final MethodChannel _keysChannel;

  /// Registers a callback invoked when the user holds Volume Up or Volume Down
  /// on Android hardware to trigger hands-free Voice Command listening.
  void listenForVolumeHold(VoidCallback onVolumeHold) {
    _keysChannel.setMethodCallHandler((call) async {
      if (call.method == 'onVolumeHold') {
        onVolumeHold();
      }
      return null;
    });
  }

  /// Opens the Android phone dialer pre-filled with [phoneNumber] via `ACTION_DIAL`.
  Future<bool> openDialer(String phoneNumber) async {
    final cleaned = phoneNumber.trim();
    if (cleaned.isEmpty) return false;
    try {
      final result = await _sosChannel.invokeMethod<bool>(
        'openDialer',
        {'phone': cleaned},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the Android SMS composer pre-filled with [phoneNumber] and [message].
  Future<bool> openSms(String phoneNumber, String message) async {
    final cleaned = phoneNumber.trim();
    if (cleaned.isEmpty) return false;
    try {
      final result = await _sosChannel.invokeMethod<bool>(
        'openSms',
        {'phone': cleaned, 'message': message},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
