import 'package:flutter_test/flutter_test.dart';

/// Lets real work (files, isolates, HTTP on this machine) finish, frame by
/// frame, until [done] says that its result is there.
///
/// Wait for the state, never for a fixed time: a busy CI machine needs longer
/// than any short time. [limit] is only the end of a wait that would never
/// succeed; the `expect` after it then says what is missing. Pass [pump] to
/// move the fake clock too, for timers and animations.
Future<void> settleUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration limit = const Duration(seconds: 15),
  Duration? pump,
}) async {
  final clock = Stopwatch()..start();
  while (!done() && clock.elapsed < limit) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(pump);
  }
}

/// [settleUntil] for a [done] that itself reads files or asks a server.
Future<void> settleUntilAsync(
  WidgetTester tester,
  Future<bool> Function() done, {
  Duration limit = const Duration(seconds: 15),
  Duration? pump,
}) async {
  final clock = Stopwatch()..start();
  while (await tester.runAsync(done) != true && clock.elapsed < limit) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(pump);
  }
}
