/// Thrown when a non-attendance write (create, update, delete, publish,
/// upload, link, revoke) is attempted while the device is offline.
///
/// Attendance sessions and attendance records remain offline-first and are
/// exempt from this guard.
class OfflineWriteException implements Exception {
  const OfflineWriteException([
    this.message = defaultMessage,
  ]);

  static const String defaultMessage =
      'No internet connection — connect to make changes.';

  /// User-facing explanation of why the write was blocked.
  final String message;

  @override
  String toString() => message;
}
