import 'package:flutter/foundation.dart';

/// Narrow boundary between features and platform permissions.
/// The default implementation is honest: nothing is granted until a real
/// platform handler is wired in and the OS confirms it.
abstract class PermissionService {
  const PermissionService();

  Future<bool> requestCamera();
  Future<bool> requestMicrophone();
  Future<bool> vibrate();
}

class UnsupportedPermissionService implements PermissionService {
  const UnsupportedPermissionService();

  @override
  Future<bool> requestCamera() async => false;

  @override
  Future<bool> requestMicrophone() async => false;

  @override
  Future<bool> vibrate() async => false;
}

/// Exposed so tests and platform code can inject a real implementation.
/// ignore: unused_element
final ValueNotifier<PermissionService> permissionService =
    ValueNotifier<PermissionService>(const UnsupportedPermissionService());
