import 'dart:io';

import 'package:test/test.dart';

import '../support/cli.dart';

const _page = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "flowgroove",
  title: "flowgroove",
  kind: "project",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: (:),
)

= flowgroove

// merged from articles/FlowGroove.typ id md-bc14 tags tags: ("музыка",), aliases aliases: (), properties properties: ("import_format": "markdown",),
== Merged from FlowGroove (2026-11-13)

= FlowGroove

title:: FlowGroove — Real\\-Time Setlist Sync
type:: article
url:: #link("https://flowgroove.app/")[flowgroove.app]

Real\\-time setlist sync for cover bands.
''';

void main() {
  test(
    'repair-merges: dry run changes nothing, --apply repairs and backs up',
    () async {
      final typst = await Process.run('typst', ['--version']);
      if (typst.exitCode != 0) {
        markTestSkipped('Typst is not installed');
        return;
      }
      final repository = Directory.current.parent.parent.absolute;
      final root = await Directory.systemTemp.createTemp('anthorum_repair_');
      final home = await Directory.systemTemp.createTemp(
        'anthorum_repair_home_',
      );
      addTearDown(() async {
        await root.delete(recursive: true);
        await home.delete(recursive: true);
      });
      final environment = {
        ...Platform.environment,
        'ANTHORUM_REPOSITORY_ROOT': repository.path,
        'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
        'HOME': home.path,
        'ANTHORUM_APP_DIR': '${home.path}/app',
      };
      final init = await _cli(['init', root.path], environment);
      expect(init.exitCode, 0, reason: init.stderr.toString());
      final file = File('${root.path}/notes/flowgroove.typ');
      await file.writeAsString(_page);

      final dry = await _cli(['repair-merges', root.path], environment);
      expect(dry.exitCode, 0, reason: dry.stderr.toString());
      expect(dry.stdout, contains('notes/flowgroove.typ | merge notes 1'));
      expect(dry.stdout, contains('dry-run: 1 pages'));
      expect(await file.readAsString(), _page);

      final run = await _cli([
        'repair-merges',
        root.path,
        '--apply',
      ], environment);
      expect(run.exitCode, 0, reason: run.stderr.toString());
      expect(run.stdout, contains('0 put back'));
      final text = await file.readAsString();
      expect(text, isNot(contains('// merged from')));
      expect(text, isNot(contains('::')));
      expect(text, contains('- url: #link("https://flowgroove.app/")'));
      expect(text, contains('tags: ("музыка",)'));
      final backups = await Directory('${home.path}/app/backups')
          .list(recursive: true)
          .where((e) => e is File && e.path.endsWith('flowgroove.typ'))
          .toList();
      expect(backups, hasLength(1));
      expect(await (backups.single as File).readAsString(), _page);
      final again = await _cli(['repair-merges', root.path], environment);
      expect(again.stdout, contains('dry-run: 0 pages'));
    },
  );
}

Future<ProcessResult> _cli(
  List<String> arguments,
  Map<String, String> environment,
) => Process.run(
  Platform.resolvedExecutable,
  [cliFile, ...arguments],
  workingDirectory: Directory.current.path,
  environment: environment,
);
