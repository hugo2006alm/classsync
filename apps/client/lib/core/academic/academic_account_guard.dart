/// Pairing credential commits, provider credential replacement, academic
/// checkpoint transactions, and local effect reconciliation share an ordering
/// boundary within this isolate. Do not retain it across pairing HTTP requests.
/// Cross-isolate native lifecycle acceptance is a separate release gate.
abstract final class AcademicAccountGuard {
  static Future<void> _tail = Future<void>.value();

  static Future<T> exclusive<T>(Future<T> Function() work) {
    final operation = _tail.then((_) => work());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
