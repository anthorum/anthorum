import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/stay_awake.dart';

import '../support/awake_calls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nested and parallel jobs hold one activity until the last', () async {
    final calls = recordAwakeCalls();
    final first = Completer<void>(), second = Completer<void>();
    final a = StayAwake.during(
      'Saving',
      () => StayAwake.during('Indexing', () => first.future),
    );
    final b = StayAwake.during('Syncing', () => second.future);
    await pumpEventQueue();
    expect(calls, ['begin Saving']);
    first.complete();
    await a;
    await pumpEventQueue();
    expect(calls, ['begin Saving']);
    second.complete();
    await b;
    await pumpEventQueue();
    expect(calls, ['begin Saving', 'end']);
  });

  test('a job that throws lets go', () async {
    final calls = recordAwakeCalls();
    await expectLater(
      StayAwake.during<void>('Saving', () async => throw StateError('no')),
      throwsStateError,
    );
    await expectLater(
      StayAwake.during<void>('Saving', () => throw StateError('no')),
      throwsStateError,
    );
    await pumpEventQueue();
    expect(calls, ['begin Saving', 'end', 'begin Saving', 'end']);
  });

  test('a channel that fails does not stop the job', () async {
    recordAwakeCalls(fail: true);
    expect(await StayAwake.during('Saving', () async => 1), 1);
    await pumpEventQueue();
  });

  test('other systems have no activity', () async {
    final calls = recordAwakeCalls();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await StayAwake.during('Saving', () async => 1), 1);
    await pumpEventQueue();
    expect(calls, isEmpty);
  });
}
