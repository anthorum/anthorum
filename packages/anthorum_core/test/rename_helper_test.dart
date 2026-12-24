import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _page = r'''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "2026-tylog-log",
  title: "The tylog page",
  kind: "note",
  tags: ("tylog", "x"),
)

= The tylog page

See https://example.org/tylog.task(1) and #tylog.ref-note("20261209-tylog")[TyLog].
- #tylog.task(id: "t1", text: "do", status: "todo", priority: "normal")
#table(columns: 2, [#tylog.tag("a")], [#tylog.date-ref("2026-12-24")[today]])
`#tylog.task(id: "raw")` and \#tylog.tag("typed")
// tylog:auto-related
- #tylog.ref-note("b", heading: "H")[B]
#tylog.attachment("/assets/tylog.pdf", kind: "file")[PDF]
''';

void main() {
  tearDown(() => helperName = oldHelperName);

  test('only the import and the calls take the new name', () {
    final renamed = renameHelperCalls(_page);
    expect(renamed.left, 2, reason: 'one in raw text, one escaped');
    expect(
      renamed.text,
      startsWith('#import "/_system/anthorum.typ" as anthorum\n'),
    );
    for (final kept in [
      'id: "2026-tylog-log"',
      'tags: ("tylog", "x")',
      'https://example.org/tylog.task(1)',
      '#anthorum.ref-note("20261209-tylog")[TyLog]',
      '`#tylog.task(id: "raw")`',
      r'\#tylog.tag("typed")',
      '// tylog:auto-related',
      '"/assets/tylog.pdf"',
      '[#anthorum.tag("a")], [#anthorum.date-ref("2026-12-24")[today]]',
    ]) {
      expect(renamed.text, contains(kept));
    }
    expect(renameHelperCalls(renamed.text, to: oldHelperName).text, _page);
    expect(renameHelperCalls(renamed.text).text, renamed.text);
  });

  test('a string in the header can hold a slash pair or a backtick', () {
    const page =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(properties: ("path": "/a//b`c", "q": "\\"["))\n'
        '#table([#tylog.tag("a") it\'s "so], [#tylog.tag("b")])\n'
        '#tylog.tag("c")\n';
    final renamed = renameHelperCalls(page);
    expect(renamed.left, 0);
    expect('#anthorum.tag('.allMatches(renamed.text), hasLength(3));
    expect(renamed.text, contains('"/a//b`c"'));
  });

  test('a call inside other code has no hash sign', () {
    const page =
        '#show: tylog.note.with(properties: ("l": (tylog.ref-note("a")[A],)))\n'
        'The word tylog.task(x) in a line.\n';
    final renamed = renameHelperCalls(page).text;
    expect(renamed, contains('(anthorum.ref-note("a")[A],)'));
    expect(renamed, contains('The word tylog.task(x) in a line.'));
    expect(enrichContentSha(renamed), enrichContentSha(page));
  });

  test('a renamed page scans to the same note', () {
    Object? scanned(String text) {
      final json = scanNote('notes/a.typ', text).toJson();
      json.removeWhere((key, _) => key == 'contentHash');
      return jsonDecode(jsonEncode(json));
    }

    final renamed = renameHelperCalls(_page).text;
    // Offsets into the text move with the longer name; the rest is equal.
    expect(scanned(renamed), scanned(_page));
    expect(
      locateTypstCalls(renamed).map((call) => call.name),
      locateTypstCalls(_page).map((call) => call.name),
    );
    expect(enrichContentSha(renamed), enrichContentSha(_page));
    expect(noteHeaderEnd(renamed), isNotNull);
  });

  test('a call put into a page takes the name the page imports', () {
    final before = helperName;
    addTearDown(() => helperName = before);
    helperName = newHelperName;
    expect(helperNameIn('#import "/_system/tylog.typ" as tylog\n'), 'tylog');
    expect(helperNameIn('plain'), 'anthorum');
  });

  group('withHelperImport', () {
    test('calls take the name the page imports', () {
      final page = renameHelperCalls(_page).text;
      expect(
        withHelperImport('$page\n#tylog.tag("late")\n'),
        '$page\n#anthorum.tag("late")\n',
      );
    });
    test('a page without an import gets the one it calls', () {
      expect(
        withHelperImport('#anthorum.tag("a")'),
        '#import "/_system/anthorum.typ" as anthorum\n\n#anthorum.tag("a")',
      );
      expect(
        withHelperImport('#tylog.tag("a")'),
        '#import "/_system/tylog.typ" as tylog\n\n#tylog.tag("a")',
      );
      expect(withHelperImport('plain'), 'plain');
    });
  });

  group('renameVaultHelper', () {
    late Directory root, backup;
    setUp(() async {
      final temp = await Directory.systemTemp.createTemp('rename-');
      addTearDown(() => temp.delete(recursive: true));
      root = Directory('${temp.path}/vault');
      backup = Directory('${temp.path}/backup');
      for (final path in [
        'notes/a.typ',
        'daily/2026/12/2026-12-24.typ',
        '_system/backups/old.typ',
        '.anthorum/local-history/a.typ',
      ]) {
        final file = File('${root.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(_page);
      }
    });

    test('without a backup it only counts', () async {
      final result = await renameVaultHelper(root);
      expect((result.notes, result.changed), (2, 2));
      expect(await File('${root.path}/notes/a.typ').readAsString(), _page);
      expect(File('${root.path}/$helperNamePath').existsSync(), isFalse);
    });

    test('it renames, keeps the originals, runs again and goes back', () async {
      final helper = utf8.encode('// helper');
      final result = await renameVaultHelper(
        root,
        backup: backup,
        helper: helper,
      );
      expect(result.changed, 2);
      expect(result.skipped, isEmpty);
      final note = File('${root.path}/notes/a.typ');
      expect(await note.readAsString(), renameHelperCalls(_page).text);
      expect(await File('${backup.path}/notes/a.typ').readAsString(), _page);
      expect(
        await File('${root.path}/_system/backups/old.typ').readAsString(),
        _page,
      );
      await loadHelperName(LocalVaultStorage(root));
      expect(helperName, newHelperName);
      expect(
        starterNoteSource(id: 'n', title: 'N'),
        startsWith(
          '#import "/_system/anthorum.typ" as anthorum\n\n'
          '#show: anthorum.note.with(',
        ),
      );

      final again = await renameVaultHelper(root, backup: backup);
      expect(again.changed, 0);
      expect(await File('${backup.path}/notes/a.typ').readAsString(), _page);

      await renameVaultHelper(
        root,
        to: oldHelperName,
        backup: Directory('${backup.path}-2'),
        helper: helper,
      );
      expect(await note.readAsString(), _page);
      await loadHelperName(LocalVaultStorage(root));
      expect(helperName, oldHelperName);
    });
  });
}
