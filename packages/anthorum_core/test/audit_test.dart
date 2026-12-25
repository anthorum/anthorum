import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

Map<String, List<int>> _bytes(Map<String, String> texts) => {
  for (final e in texts.entries) e.key: utf8.encode(e.value),
};

final _repo = {
  'lib/main.dart': "import 'app.dart';\nvoid main() => run();\n",
  'lib/app.dart':
      "import 'barrel.dart';\npart 'app_menu.dart';\n"
      'void run() { openMenu(); shout(); }\n',
  'lib/app_menu.dart': "part of 'app.dart';\nvoid openMenu() {}\n",
  'lib/barrel.dart': "export 'words.dart';\nexport 'lonely.dart';\n",
  'lib/words.dart':
      "void shout() {}\n"
      'extension Loud on String {\n  String get louder => this;\n  void hush(int n) => run();\n}\n',
  'lib/lonely.dart': '// shout\nvoid nobodyCalls() {}\n',
  'lib/other.dart': "import 'barrel.dart';\nfinal a = 'x'.louder;\n",
  'test/words_test.dart':
      "import '../lib/barrel.dart';\nvoid main() { shout(); }\n",
  'tool/count.py': 'print(1)\n',
  'docs/guide é one.md': '# Guide\n',
  'design/a.json': '{}\n',
  'data/list.csv': 'a,b\n',
};

void main() {
  group('the list', () {
    test('holds every file once, by kind, in slices of the asked size', () {
      final files = {
        ..._bytes(_repo),
        'assets/dot.png': [0, 1, 2],
      };
      final rows = auditLedger(files, lines: 4);
      expect(rows.map((r) => r.path).toSet(), files.keys.toSet());
      expect(rows, hasLength(files.length));
      String kind(String path) => rows.firstWhere((r) => r.path == path).kind;
      expect(kind('lib/app.dart'), 'code');
      expect(kind('test/words_test.dart'), 'tests');
      expect(kind('docs/guide é one.md'), 'docs');
      expect(kind('design/a.json'), 'design');
      expect(kind('assets/dot.png'), 'data');
      for (final slice in rows.map((r) => r.slice).toSet()) {
        final own = rows.where((r) => r.slice == slice).toList();
        expect(own.map((r) => r.kind).toSet(), hasLength(1));
        final lines = own.fold(0, (n, r) => n + r.lines);
        expect(lines <= 4 || own.length == 1, isTrue);
      }
      expect(decodeAuditLedger(encodeAuditLedger(rows)), rows);
    });

    test('refuses a path that would break a row', () {
      expect(() => auditLedger(_bytes({'a\tb': ''})), throwsFormatException);
    });
  });

  test('users are followed through parts and libraries that only export', () {
    final files = _bytes(_repo);
    final users = FileUsers(
      buildRepoMap(files, repo: 'a/b'),
      (path) => _repo[path],
    );
    expect(users.of('lib/app_menu.dart'), ['lib/app.dart']);
    expect(users.of('lib/words.dart'), [
      'lib/app.dart',
      'lib/other.dart', // a member of the extension, never its name
      'test/words_test.dart',
    ]);
    expect(users.of('lib/lonely.dart'), isEmpty);
  });

  test('a slice says who uses a file, its tests and its dead code', () {
    final files = _bytes(_repo);
    final rows = auditLedger(files);
    final text = auditFacts(
      rows,
      files,
      buildRepoMap(files, repo: 'a/b'),
      changed: {'lib/words.dart': '2026-12-01'},
      cycles: {'lib/app.dart': 'cycle of 2'},
    );
    List<String> row(String path) => text
        .split('\n')
        .map((l) => l.split('\t'))
        .firstWhere((cells) => cells.first == path);
    expect(row('lib/words.dart')[2], '2/0/1');
    expect(row('lib/words.dart')[3], '1 words_test.dart');
    expect(row('lib/words.dart').last, '2026-12-01');
    expect(row('lib/lonely.dart')[2], 'nobody');
    expect(row('lib/lonely.dart')[4], contains('unused'));
    expect(row('lib/app.dart')[5], 'cycle of 2');
    expect(row('lib/main.dart')[2], 'entry');
    expect(text.split('\n'), hasLength(rows.length + 1));
  });

  test('a cut-off mark counts as unread', () {
    const sha = '0123456789abcdef';
    expect(decodeAuditMarks('a\t$sha\nb\t0123'), [(path: 'a', sha: sha)]);
  });

  group('the command', () {
    late Directory built, temp;
    late String command, repo, state;

    // Compiled once: ten calls from source take a minute.
    setUpAll(() async {
      built = await Directory.systemTemp.createTemp('audit-command-');
      command = '${built.path}/anthorum';
      final run = await Process.run(Platform.resolvedExecutable, [
        'compile', 'exe', 'bin/anthorum.dart', '-o', command, //
      ]);
      expect(run.exitCode, 0, reason: '${run.stderr}');
    });
    tearDownAll(() => built.delete(recursive: true));

    Future<ProcessResult> git(List<String> args) =>
        Process.run('git', ['-C', repo, ...args]);
    Future<ProcessResult> audit(List<String> args) => Process.run(command, [
      'audit',
      repo,
      state,
      ...args,
    ], stdoutEncoding: utf8);

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('audit-test-');
      repo = '${temp.path}/repo';
      state = '${temp.path}/state';
      for (final e in _repo.entries) {
        final file = File('$repo/${e.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(e.value);
      }
      await git(['init', '-q']);
      await git(['add', '.']);
    });
    tearDown(() => temp.delete(recursive: true));

    test('names what is unread, stale, new and gone', () async {
      File('$repo/untracked.txt').writeAsStringSync('x');
      // No commit yet: `start` needs one.
      await git([
        '-c', 'user.name=t', '-c', 'user.email=t@example.org', //
        'commit', '-qm', 'x',
      ]);
      final start = await audit(['start', 'one', '--lines', '8']);
      expect(start.exitCode, 0, reason: '${start.stderr}');
      expect(start.stdout, contains('${_repo.length} files'));
      expect((await audit(['start', 'one'])).exitCode, isNot(0));
      expect((await audit(['start', '../one'])).exitCode, isNot(0));

      final rows = decodeAuditLedger(
        File('$state/one/ledger.tsv').readAsStringSync(),
      );
      final slices = {for (final r in rows) r.slice};
      // Readers of different slices at the same time.
      final runs = await Future.wait([
        for (final n in slices.where((n) => n != slices.last))
          audit(['read', 'one', '$n', '--all']),
      ]);
      expect(runs.map((r) => r.exitCode).toSet(), {0});
      final wrong = await audit([
        'read',
        'one',
        '${slices.last}',
        'lib/a.dart',
      ]);
      expect(wrong.exitCode, isNot(0));

      final last = rows.where((r) => r.slice == slices.last).toList();
      var status = '${(await audit(['status', 'one'])).stdout}';
      expect(
        status,
        contains(
          'all: read ${rows.length - last.length} of ${rows.length} files',
        ),
      );
      for (final r in last) {
        expect(status, contains('  ${r.path} (slice ${r.slice})'));
      }
      expect(status, isNot(contains('untracked.txt')));

      File('$repo/lib/app.dart').writeAsStringSync('// edited\n');
      File('$repo/lib/other.dart').deleteSync();
      File('$repo/new.md').writeAsStringSync('new\n');
      await git(['add', '-A', 'new.md', 'lib']);
      status = '${(await audit(['status', 'one'])).stdout}';
      expect(status, contains('changed after it was read: 1\n  lib/app.dart'));
      expect(status, contains('new, in no slice: 1\n  new.md'));
      expect(status, contains('gone since the start: 1\n  lib/other.dart'));

      final slice = await audit(['slice', 'one', '1']);
      expect(slice.exitCode, 0, reason: '${slice.stderr}');
      expect(slice.stdout, startsWith('path\tlines\tusers'));
    });
  });
}
