import 'dart:async';

import 'package:anthorum/p2p/serial_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a start asked for during a slow stop waits for the stop', () async {
    // The P2P node is one per app: a stop that finished after the next
    // start switched the new node off ("P2P node is not running").
    final runner = SerialRunner();
    final events = <String>[];
    final stopGate = Completer<void>();
    final stop = runner.run(() async {
      events.add('stop begins');
      await stopGate.future;
      events.add('node stopped');
    });
    final start = runner.run(() async => events.add('node started'));
    await Future<void>.delayed(Duration.zero);
    expect(events, ['stop begins']);
    stopGate.complete();
    await Future.wait([stop, start]);
    expect(events, ['stop begins', 'node stopped', 'node started']);
  });

  test(
    'a failed step reaches its caller and does not block the next',
    () async {
      final runner = SerialRunner();
      final failed = runner.run<void>(() async => throw StateError('no node'));
      final next = runner.run(() async => 'started');
      await expectLater(failed, throwsStateError);
      expect(await next, 'started');
    },
  );
}
