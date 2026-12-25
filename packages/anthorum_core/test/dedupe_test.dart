import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Decision, redirectDecisionSource;

void main() {
  tearDownAll(() => _app.delete(recursive: true));
  test(
    'dedupe reports dry-run and safely applies supported duplicate fixes',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_dedupe_');
      addTearDown(() => root.delete(recursive: true));
      await _write(root, '.anthorum/settings.json', '{"version":5}');
      await _write(
        root,
        'articles/Home.typ',
        _note('article-copy', 'Home', 'article', 'same-hash', 'home body'),
      );
      await _write(
        root,
        'articles/A descriptive article.typ',
        _note(
          'article-copy',
          'A descriptive article',
          'article',
          'same-hash',
          'home body',
        ),
      );
      await _write(
        root,
        'daily/2022/01/2022-01-05.typ',
        _note('2022-01-05', '2022-01-05', 'daily', null, 'canonical body'),
      );
      await _write(
        root,
        'daily/2022/01/2022-01-05-01.typ',
        _note('2022-01-05', '2022-01-05 twin', 'daily', null, 'twin body'),
      );
      await _write(
        root,
        'articles/Different one.typ',
        _note(
          'different-hashes',
          'Different one',
          'article',
          'hash-one',
          'one',
        ),
      );
      await _write(
        root,
        'articles/Different two.typ',
        _note(
          'different-hashes',
          'Different two',
          'article',
          'hash-two',
          'two',
        ),
      );
      // Same title + differing content: nothing safe to do automatically.
      await _write(
        root,
        'articles/Twin title.typ',
        _note('same-title', 'Twin title', 'article', 'hash-a', 'alpha'),
      );
      await _write(
        root,
        'articles/Twin title (2).typ',
        _note('same-title', 'Twin title', 'article', 'hash-b', 'beta'),
      );
      final before = await _snapshot(root);

      final dryRun = await _cli(['dedupe', root.path]);

      expect(dryRun.exitCode, 0, reason: dryRun.stderr.toString());
      expect(
        dryRun.stdout,
        contains(
          'article-copy | dry-run: keep articles/A descriptive article.typ, delete articles/Home.typ',
        ),
      );
      expect(
        dryRun.stdout,
        contains(
          '2022-01-05 | dry-run: merge daily/2022/01/2022-01-05-01.typ into daily/2022/01/2022-01-05.typ',
        ),
      );
      expect(dryRun.stdout, contains('different-hashes | dry-run: reassign'));
      expect(
        dryRun.stdout,
        contains(
          'same-title | skipped: identical titles with differing content — merge by hand',
        ),
      );
      expect(
        dryRun.stdout,
        contains(
          'Summary: groups=4 deletions=2 merges=1 reassigned=1 skipped=1',
        ),
      );
      expect(await _snapshot(root), before);
      expect(
        await Directory('${root.path}/_system/decisions').exists(),
        isFalse,
      );

      final applied = await _cli(['dedupe', root.path, '--apply']);

      expect(applied.exitCode, 0, reason: applied.stderr.toString());
      expect(applied.stdout, contains('article-copy | applied: keep'));
      expect(applied.stdout, contains('2022-01-05 | applied: merge'));
      expect(await File('${root.path}/articles/Home.typ').exists(), isFalse);
      expect(
        await File('${root.path}/articles/A descriptive article.typ').exists(),
        isTrue,
      );
      expect(
        await File('${root.path}/daily/2022/01/2022-01-05-01.typ').exists(),
        isFalse,
      );
      expect(
        await File('${root.path}/daily/2022/01/2022-01-05.typ').readAsString(),
        contains('== Merged from duplicate\n\ntwin body\n'),
      );
      expect(
        await File('${root.path}/articles/Different one.typ').exists(),
        isTrue,
      );
      expect(
        await File('${root.path}/articles/Different two.typ').exists(),
        isTrue,
      );
      // The older owner keeps the colliding id; the newer one was reassigned.
      expect(
        await File('${root.path}/articles/Different one.typ').readAsString(),
        contains('id: "different-hashes",'),
      );
      expect(
        await File('${root.path}/articles/Different two.typ').readAsString(),
        contains('id: "different-hashes-2",'),
      );
      final decisionLog = await File(
        '${root.path}/_system/decisions/cli.jsonl',
      ).readAsString();
      final split = Decision.parseLog(decisionLog).single;
      expect(split.source, redirectDecisionSource);
      expect(split.item, 'different-hashes');
      expect(split.target, 'different-hashes-2');
      expect(split.context, 'dedupe-split:articles/Different two.typ');

      // The index and the donor must describe what is now on disk. They used
      // to be left untouched by --apply, and the donor *syncs*, so a deleted
      // note and a reassigned id propagated to every device as though they
      // were still current.
      expect(applied.stdout, contains('republished donor'));
      final index =
          jsonDecode(
                utf8.decode(
                  gzip.decode(
                    await File('${root.path}/_index/index.json').readAsBytes(),
                  ),
                ),
              )
              as Map<String, Object?>;
      final paths = {
        for (final note in (index['notes'] as List).cast<Map>())
          note['path'] as String,
      };
      expect(
        paths,
        isNot(contains('articles/Home.typ')),
        reason: 'a deleted note must not survive in the index',
      );
      expect(paths, contains('articles/A descriptive article.typ'));
      expect(
        paths,
        isNot(contains('daily/2022/01/2022-01-05-01.typ')),
        reason: 'a merged-away note must not survive either',
      );

      final donors = Directory('${root.path}/_system/index')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(donors, hasLength(1));
      final donor =
          jsonDecode(await donors.single.readAsString())
              as Map<String, Object?>;
      final donorPaths = {
        for (final note in (donor['notes'] as List).cast<Map>())
          note['path'] as String,
      };
      expect(
        donorPaths,
        isNot(contains('articles/Home.typ')),
        reason: 'peers must not inherit a note this machine deleted',
      );
      // dedupe leaves the same-title pair; the index that --apply rebuilds
      // gives the copy its own id and puts it in Incoming (GF.3c), and keeps
      // both files.
      expect(
        await File('${root.path}/articles/Twin title.typ').readAsString(),
        allOf(contains('id: "same-title",'), contains('alpha')),
      );
      expect(
        await File('${root.path}/articles/Twin title (2).typ').readAsString(),
        allOf(contains('id: "same-title-2",'), contains('beta')),
      );
    },
  );
}

String _note(String id, String title, String kind, String? hash, String body) =>
    '''#show: tylog.note.with(
  id: "$id",
  title: "$title",
  kind: "$kind",
  properties: ${hash == null ? '(:)' : '("import_sha256": "$hash",)'},
)
= $title

$body
''';

Future<void> _write(Directory root, String path, String source) async {
  final file = File('${root.path}/$path');
  await file.parent.create(recursive: true);
  await file.writeAsString(source);
}

Future<Map<String, String>> _snapshot(Directory root) async {
  final files = await root
      .list(recursive: true)
      .where((entity) => entity is File)
      .cast<File>()
      .toList();
  files.sort((a, b) => a.path.compareTo(b.path));
  return {for (final file in files) file.path: await file.readAsString()};
}

Future<ProcessResult> _cli(List<String> arguments) => Process.run(
  Platform.resolvedExecutable,
  ['--suppress-analytics', 'run', 'bin/anthorum.dart', ...arguments],
  workingDirectory: Directory.current.path,
  environment: {
    'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
    'ANTHORUM_APP_DIR': _app.path,
  },
);

final _app = Directory.systemTemp.createTempSync('anthorum_dedupe_app_');
