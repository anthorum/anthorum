// `dedupe --apply` loses nothing a person wrote.
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import 'cli_runner.dart';

void main() {
  late CliRunner cli;
  late Directory root;

  setUpAll(() async => cli = await CliRunner.build());
  tearDownAll(() => cli.dispose());

  Future<void> write(String path, String text) async {
    final file = File('${root.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  File file(String path) => File('${root.path}/$path');

  Future<ProcessResult> dedupe() => cli(['dedupe', root.path, '--apply']);

  File backup(String path) => File(
    '${Directory('${cli.app.path}/backups').listSync().single.path}/$path',
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_dedupe_');
    if (await cli.app.exists()) await cli.app.delete(recursive: true);
    addTearDown(() => root.delete(recursive: true));
    await write('.anthorum/settings.json', '{"version":5}');
  });

  String article(String title, String extra, String body) =>
      '#show: tylog.note.with(id: "a1", title: "$title", kind: "article", '
      '$extra properties: ("import_sha256": "same",))\n= $title\n\n$body\n';

  test('articles of one import with other text both stay', () async {
    final first = article('Long title', '', 'As imported.');
    final second = article('Home', '', 'As imported. My remark.');
    await write('articles/Long title.typ', first);
    await write('articles/Home.typ', second);
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(run.stdout, contains('a1 | skipped: same import but'));
    expect(await file('articles/Long title.typ').readAsString(), first);
    expect(await file('articles/Home.typ').readAsString(), second);
  });

  test('other text above the header keeps both articles', () async {
    const helper = '#import "/_system/tylog.typ" as tylog\n';
    final first = '$helper${article('Long title', '', 'Same.')}';
    final second = '${helper}My remark above.\n${article('Home', '', 'Same.')}';
    await write('articles/Long title.typ', first);
    await write('articles/Home.typ', second);
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(run.stdout, contains('a1 | skipped: same import but'));
    expect(await file('articles/Long title.typ').readAsString(), first);
    expect(await file('articles/Home.typ').readAsString(), second);
  });

  test('the helper import alone is no difference', () async {
    await write('articles/Long title.typ', article('Long title', '', 'Same.'));
    await write(
      'articles/Home.typ',
      '#import "/_system/tylog.typ" as tylog\n\n'
          '${article('Home', '', 'Same.')}',
    );
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(await file('articles/Home.typ').exists(), false);
  });

  test('a second page of a day keeps the text above its header', () async {
    const day = '2022-01-06';
    final header =
        '#show: tylog.note.with(id: "$day", title: "$day", kind: "daily")\n';
    await write('daily/2022/01/$day.typ', '$header= $day\n\nMorning.\n');
    await write(
      'daily/2022/01/$day-01.typ',
      '#import "/_system/tylog.typ" as tylog\nBefore the header.\n'
          '$header= $day\n',
    );
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(
      await file('daily/2022/01/$day.typ').readAsString(),
      contains('Before the header.'),
    );
  });

  test('skipped pages stay as they were and are listed again', () async {
    String page(String id, String kind, String body) =>
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "$id", title: "Twin", kind: "$kind", '
        'properties: ("import_sha256": "$id",))\n= Twin\n\n$body\n';
    final skipped = {
      'articles/x.typ': page('dbl-x', 'article', 'One.'),
      'articles/x (1).typ': page('dbl-x', 'article', 'Two.'),
      'notes/y.typ': page('dbl-y', 'note', 'One.'),
      'notes/y (1).typ': page('dbl-y', 'note', 'Two.'),
    };
    for (final MapEntry(:key, :value) in skipped.entries) {
      await write(key, value);
    }
    // A pair that is merged, so that the reindex after apply runs.
    await write('articles/Long title.typ', article('Long title', '', 'Same.'));
    await write('articles/Home.typ', article('Home', '', 'Same.'));
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(run.stdout, contains('Reindexed'));
    for (final MapEntry(:key, :value) in skipped.entries) {
      expect(await file(key).readAsString(), value, reason: key);
    }
    final again = await cli(['dedupe', root.path]);
    expect(again.stdout, contains('dbl-x | skipped'));
    expect(again.stdout, contains('dbl-y | skipped'));
    expect(again.stdout, contains('groups=2 '));
    // The app's own index, now or on another device, leaves them alone too.
    final storage = LocalVaultStorage(root);
    await VaultMaintenance(storage, publishDonor: false).buildIndex();
    for (final MapEntry(:key, :value) in skipped.entries) {
      expect(await file(key).readAsString(), value, reason: key);
    }
    // A copy made later is not one of them.
    await write('notes/y (1) copy.typ', skipped['notes/y (1).typ']!);
    await VaultMaintenance(storage, publishDonor: false).buildIndex();
    expect(
      await file('notes/y (1) copy.typ').readAsString(),
      contains('id: "dbl-y-'),
    );
  });

  test('a removed copy leaves its tags and a backup', () async {
    final copy = article(
      'Home',
      'tags: ("shop",), aliases: ("Start",),',
      'Same.',
    );
    await write('articles/Long title.typ', article('Long title', '', 'Same.'));
    await write('articles/Home.typ', copy);
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(await file('articles/Home.typ').exists(), false);
    final kept = scanNote(
      'articles/Long title.typ',
      await file('articles/Long title.typ').readAsString(),
    );
    expect(kept.tags, contains('shop'));
    expect(kept.aliases, contains('Start'));
    expect(run.stdout, contains('Backup: ${cli.app.path}/backups/dedupe-'));
    expect(await backup('articles/Home.typ').readAsString(), copy);
  });

  test('a second page of a day keeps header, top text and place', () async {
    const day = '2022-01-05';
    await write(
      'daily/2022/01/$day.typ',
      '#show: tylog.note.with(id: "$day", title: "$day", kind: "daily", tags: ("a",))\n'
          '= $day\n\nMorning.\n\n// tylog:auto-entities\n== Mentions\n',
    );
    final twin =
        '#show: tylog.note.with(id: "$day", title: "$day", kind: "daily", '
        'tags: ("b",), properties: ("mood": "good",))\n'
        'Above the title.\n\n= $day\n\nEvening.\n';
    await write('daily/2022/01/$day-01.typ', twin);
    final run = await dedupe();
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final text = await file('daily/2022/01/$day.typ').readAsString();
    final note = scanNote('daily/2022/01/$day.typ', text);
    expect(note.tags, containsAll(['a', 'b']));
    expect(note.properties, containsPair('mood', 'good'));
    expect(text, contains('Above the title.'));
    expect(
      text.indexOf('Evening.'),
      allOf(greaterThan(0), lessThan(text.indexOf('// tylog:auto-entities'))),
    );
    expect(await backup('daily/2022/01/$day-01.typ').readAsString(), twin);
  });

  test('says when the new ids could not be recorded', () async {
    for (final title in ['One', 'Two']) {
      await write(
        'articles/$title.typ',
        '#show: tylog.note.with(id: "x", title: "$title", kind: "article")\n$title\n',
      );
    }
    // A file where the folder of the decisions belongs.
    await write('_system/decisions', '');
    final run = await dedupe();
    expect(run.exitCode, 1);
    expect(run.stderr, contains('x | the new ids are set, but not recorded'));
  });
}
