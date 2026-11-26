import 'dart:developer' as developer;

/// Minimal structured logger. Never logs message text or user content.
abstract final class AppLogger {
  static void error(String where, Object error, [StackTrace? stack]) {
    developer.log(
      'ERROR $where: ${error.runtimeType}',
      name: 'neurosense_x',
      level: 1000,
      error: error.toString(),
      stackTrace: stack,
    );
  }

  static void info(String where, String message) {
    developer.log('INFO $where: $message', name: 'neurosense_x', level: 800);
  }
}
