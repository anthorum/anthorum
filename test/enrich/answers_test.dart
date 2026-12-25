import 'dart:async';
import 'dart:io';

import 'package:anthorum/enrich_support.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  test('a request for suggestions that was not saved says so', () async {
    final dir = await Directory.systemTemp.createTemp('enrich-request');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    expect(await requestSuggestions(storage), isTrue);
    expect(await storage.exists('_system/enrich/run-request.json'), isTrue);
    // A file stands where the folder should be.
    final broken = await Directory.systemTemp.createTemp('enrich-request');
    addTearDown(() => deleteTempDir(broken));
    File('${broken.path}/_system').writeAsStringSync('');
    expect(await requestSuggestions(LocalVaultStorage(broken)), isFalse);
  });

  test("an answer for another day waits its turn and isn't lost", () async {
    final answers = OneAnswerAtATime();
    final gate = Completer<void>();
    final done = <String>[];
    final first = answers.run(() async {
      await gate.future;
      done.add('day A');
      throw StateError('disk full');
    });
    final second = answers.run(() async => done.add('day B'));
    var busy = 0;
    await answers.run(() async => done.add('again'), onBusy: () => busy++);
    expect(done, isEmpty);
    expect(busy, 1);
    gate.complete();
    await expectLater(first, throwsStateError);
    await second;
    expect(done, ['day A', 'day B']);
  });
}
