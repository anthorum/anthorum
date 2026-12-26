import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/src/age.dart';
import 'package:test/test.dart';

Future<ProcessResult> _cli(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['run', 'bin/anthorum.dart', ...args],
);

void main() {
  test(
    'share-build then share-open',
    timeout: const Timeout(Duration(minutes: 4)),
    () async {
      final tmp = await Directory.systemTemp.createTemp('share-cli-');
      addTearDown(() => tmp.delete(recursive: true));
      final vault = '${tmp.path}/vault';
      expect((await _cli(['init', vault])).exitCode, 0);
      await File('$vault/notes/family-a.typ').writeAsString('''
#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "family-a", title: "Person A", kind: "person",
  tags: ("family-tree",), properties: ("born": "1950-01-01",))
Knows #tylog.ref-note("secret")[a secret].
''');
      await File('$vault/notes/secret.typ').writeAsString('''
#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "secret", title: "Secret", kind: "note")
''');
      await Directory('$vault/_system/shares').create(recursive: true);
      await File('$vault/_system/shares/family.json').writeAsString(
        jsonEncode({
          'schema': 1,
          'id': 'family',
          'name': 'Family',
          'select': {
            'tags': ['family-tree'],
          },
          'password': false,
        }),
      );
      expect((await _cli(['index', vault])).exitCode, 0);

      final out = '${tmp.path}/family.anthorumshare';
      final dry = await _cli([
        'share-build',
        vault,
        'family',
        out,
        '--dry-run',
      ]);
      expect(dry.exitCode, 0, reason: '${dry.stderr}');
      expect(dry.stdout, contains('family v1: 1 notes'));
      expect(
        Directory(
          '$vault/_system/shares',
        ).listSync().map((f) => f.uri.pathSegments.last),
        ['family.json'],
      );
      expect(await File(out).exists(), isFalse);

      final build = await _cli([
        'share-build',
        vault,
        'family',
        out,
        '--owner',
        'Owner',
      ]);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');
      expect(build.stdout, contains('family v1: 1 notes'));
      expect(build.stdout, contains('1 links cut'));
      expect(build.stdout, contains('warning: personNotesWithoutPassword'));
      final record = jsonDecode(
        await File('$vault/_system/shares/family.json').readAsString(),
      );
      expect(record['version'], 1);

      // Asked to lock a share that is set to go without a password: no file,
      // never an open one.
      final recipient = (await AgeIdentity.generate()).recipient;
      for (final lock in [
        ['--passphrase', 'kebu-trax'],
        ['--recipient', recipient],
        ['--recipient', recipient, '--passphrase', 'kebu-trax'],
      ]) {
        final open = '${tmp.path}/open.anthorumshare';
        final refused = await _cli([
          'share-build',
          vault,
          'family',
          open,
          ...lock,
        ]);
        expect(refused.exitCode, 64, reason: '${refused.stdout}');
        expect(await File(open).exists(), isFalse);
      }

      final space = '${tmp.path}/space';
      final open = await _cli(['share-open', out, space]);
      expect(open.exitCode, 0, reason: '${open.stdout}\n${open.stderr}');
      final note = await File('$space/notes/family-a.typ').readAsString();
      expect(note, contains('a secret'));
      expect(note, isNot(contains('"secret"')));
      expect(await File('$space/_system/share.json').exists(), isTrue);
      expect((await _cli(['share-open', out, space])).exitCode, isNot(0));

      // With the password checkbox on, a passphrase is made and printed.
      final record2 = {...record as Map, 'password': true};
      await File(
        '$vault/_system/shares/family.json',
      ).writeAsString(jsonEncode(record2));
      final locked = '${tmp.path}/locked.anthorumshare';
      final build2 = await _cli(['share-build', vault, 'family', locked]);
      expect(build2.exitCode, 0, reason: '${build2.stdout}\n${build2.stderr}');
      final phrase = RegExp(
        r'passphrase: (\S+)',
      ).firstMatch('${build2.stdout}')![1]!;
      final space2 = '${tmp.path}/space2';
      expect((await _cli(['share-open', locked, space2])).exitCode, 1);
      final open2 = await _cli([
        'share-open',
        locked,
        space2,
        '--passphrase',
        phrase,
      ]);
      expect(open2.exitCode, 0, reason: '${open2.stdout}\n${open2.stderr}');
      expect(open2.stdout, contains('family v2'));

      // From standard input, so it is not in the shell's history.
      final typed = '${tmp.path}/typed.anthorumshare';
      final build3 = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'share-build',
        vault,
        'family',
        typed,
        '--passphrase',
        '-',
      ]);
      // Spaces at its ends are left out, as where the app asks for it.
      build3.stdin.writeln(' kebu-trax-mipo ');
      await build3.stdin.close();
      expect(
        await build3.stdout.transform(utf8.decoder).join(),
        isNot(contains('kebu')),
      );
      expect(await build3.exitCode, 0);
      final open3 = await _cli([
        'share-open',
        typed,
        '${tmp.path}/space3',
        '--passphrase',
        'kebu-trax-mipo',
      ]);
      expect(open3.exitCode, 0, reason: '${open3.stderr}');
    },
  );
}
