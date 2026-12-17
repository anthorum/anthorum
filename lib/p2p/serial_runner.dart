import 'dart:async';

/// Runs async steps one at a time, in the order they were asked for.
///
/// The P2P node is one per app (a native singleton), so starting it for one
/// vault while an older service is still stopping it must wait: otherwise
/// the late stop switches off the node the new service just started, and
/// every call then fails with "P2P node is not running".
class SerialRunner {
  Future<void> _tail = Future<void>.value();

  /// Runs [step] after every step asked for before it has finished. A step
  /// that throws hands its error to its own caller only.
  Future<T> run<T>(Future<T> Function() step) {
    final result = _tail.then((_) => step());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
