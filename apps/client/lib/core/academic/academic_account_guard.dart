/// A connection test, synced credential replacement, and an academic refresh
/// share one ordering boundary. A request using the old login cannot repopulate
/// the local cache after the new login has been accepted in this process.
abstract final class AcademicAccountGuard {
  static Future<void> _tail = Future<void>.value();

  static Future<T> exclusive<T>(Future<T> Function() work) {
    final operation = _tail.then((_) => work());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
