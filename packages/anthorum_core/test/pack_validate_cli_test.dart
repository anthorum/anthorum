import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

Future<int> validate(String note) async {
  final bytes = utf8.encode(note);
  final manifest = utf8.encode(
    jsonEncode({
      'schema': 1,
      'id': 'p',
      'files': [
        {'path': 'notes/a.typ', 'sha256': sha256.convert(bytes).toString()},
      ],
    }),
  );
  final zip = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(ArchiveFile('notes/a.typ', bytes.length, bytes));
  final dir = await Directory.systemTemp.createTemp('pv_');
  addTearDown(() => dir.delete(recursive: true));
  final file = File('${dir.path}/p.anthorumpack')
    ..writeAsBytesSync(ZipEncoder().encode(zip));
  final r = await Process.run(Platform.resolvedExecutable, [
    'run',
    'bin/anthorum.dart',
    'pack-validate',
    file.path,
  ]);
  return r.exitCode;
}

Future<ProcessResult> cli(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['run', 'bin/anthorum.dart', ...args],
);

void main() {
  test('pack-vault builds a vault pack that pack-validate accepts', () async {
    final dir = await Directory.systemTemp.createTemp('pv_');
    addTearDown(() => dir.delete(recursive: true));
    final vault = Directory('${dir.path}/vault');
    for (final (path, text) in [
      ('notes/a.typ', '#import "/_system/tylog.typ" as tylog\n__iso_p3__'),
      ('.hidden', 'x'),
      ('.git/config', 'x'),
    ]) {
      File('${vault.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    final out = '${dir.path}/v.anthorumpack';
    final args = ['pack-vault', vault.path, 'demo', 'Demo', '1.0.0', out];
    final built = await cli([...args, '--requires-app', '>=1.2.0']);
    expect(built.exitCode, 0, reason: '${built.stderr}');
    final digest = sha256.convert(File(out).readAsBytesSync());
    expect(built.stdout, contains('demo 1.0.0: 1 files, sha256 $digest'));
    final checked = await cli(['pack-validate', out]);
    expect(checked.exitCode, 0, reason: '${checked.stderr}');
    expect(checked.stdout, contains('kind: vault'));

    expect((await cli([...args, '--requires-app', 'soon'])).exitCode, 64);
    File('${vault.path}/_system/settings/ai.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    final refused = await cli(args);
    expect(refused.exitCode, 1);
    expect(refused.stderr, contains('_system/settings/ai.json'));
  });

  test(
    'pack-validate accepts a tylog-only note and rejects other imports',
    () async {
      expect(await validate('#import "/_system/tylog.typ" as tylog\nhi'), 0);
      expect(await validate('#import "../course.typ": *\nhi'), 1);
    },
  );
}
