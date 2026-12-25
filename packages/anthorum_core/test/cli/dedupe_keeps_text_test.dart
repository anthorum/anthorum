// `dedupe --apply` loses nothing a person wrote.
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory root, app;

  Future<void> write(String path, String text) async {
    final file = File('${root.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  File file(String path) => File('${root.path}/$path');

  Future<ProcessResult> dedupe() => Process.run(
    Platform.resolvedExecutable,
    ['run', 'bin/anthorum.dart', 'dedupe', root.path, '--apply'],
    environment: {
      'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
      'ANTHORUM_APP_DIR': app.path,
    },
  );

  File backup(String path) =>
      File('${Directory('${app.path}/backups').listSync().single.path}/$path');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_dedupe_');
    app = await Directory.systemTemp.createTemp('anthorum_dedupe_app_');
    addTearDown(() => root.delete(recursive: true));
    addTearDown(() => app.delete(recursive: true));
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
    expect(run.stdout, contains('Backup: ${app.path}/backups/dedupe-'));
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
