@TestOn('!windows')
library;

import 'dart:io';

import 'package:anthorum_core/storage.dart' show writeFileAtomicSync;
import 'package:flutter_test/flutter_test.dart';

/// Runs a program whose background worker is stuck in a file call, as a folder
/// listing is while macOS asks for permission, and whose main part is done.
/// A named pipe nobody writes to never answers either.
Future<Process> _quitWhileStuck(
  Directory folder, {
  required bool limited,
}) async {
  final pipe = '${folder.path}/pipe';
  expect(Process.runSync('mkfifo', [pipe]).exitCode, 0);
  final program = File('${folder.path}/quit.dart');
  writeFileAtomicSync(
    program,
    '''
import 'dart:io';
import 'dart:isolate';
import '${File('lib/exit_limit.dart').absolute.uri}';

void stuck(SendPort ready) {
  ready.send(null);
  File(${_quoted(pipe)}).openSync();
}

Future<void> main() async {
  final ready = ReceivePort();
  await Isolate.spawn(stuck, ready.sendPort);
  await ready.first;
  await Future<void>.delayed(const Duration(milliseconds: 200));
  ${limited ? 'endProcessWithin(const Duration(seconds: 1));' : ''}
  stdout.writeln('done');
}
'''
        .codeUnits,
  );
  final dart =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart';
  return Process.start(dart, [program.path]);
}

String _quoted(String text) => "r'$text'";

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('anthorum-limit-'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<bool> endsAfterItsWork({required bool limited}) async {
    final process = await _quitWhileStuck(folder, limited: limited);
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    await process.stdout.first; // Its own work is done.
    return process.exitCode
        .then((_) => true)
        .timeout(const Duration(seconds: 5), onTimeout: () => false);
  }

  test('a stuck worker keeps a program from ending', () async {
    expect(await endsAfterItsWork(limited: false), isFalse);
  });

  test('endProcessWithin ends it all the same', () async {
    expect(await endsAfterItsWork(limited: true), isTrue);
  });
}
