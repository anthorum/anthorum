import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// Every writer's *actual output* has to compile.
///
/// `scanNote` is deliberately lenient — it read `kind: "note"  properties: (…)`
/// back as a perfectly good note, so a parse-based test passes on output Typst
/// rejects. That leniency is why 167 real notes stopped compiling with nothing
/// failing in CI. The fixture in `typst/tylog/tests/app_written.typ` proves a
/// hand-written shape compiles; this proves the shape the writer *produces*
/// does, which is the half that was missing.
///
/// Skipped when `typst` isn't on PATH (`make test-typst` is the gate that
/// always has it).
void main() {
  final repoRoot = Directory.current.path.endsWith('packages/anthorum_core')
      ? Directory.current.parent.parent.path
      : Directory.current.path;

  // Typst refuses a source file outside `--root`, so the scratch files have to
  // live inside the repo. `.dart_tool` is already ignored.
  final tmp = Directory('$repoRoot/.dart_tool/anthorum_writer_test');
  setUpAll(() => tmp.createSync(recursive: true));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  final hasTypst = Process.runSync('which', ['typst']).exitCode == 0;

  void expectCompiles(String label, String body) {
    if (!hasTypst) {
      markTestSkipped('typst not on PATH');
      return;
    }
    final file = File('${tmp.path}/${label.replaceAll(' ', '-')}.typ')
      ..writeAsStringSync('#import "/typst/tylog/lib.typ" as tylog\n$body');
    final result = Process.runSync('typst', [
      'compile',
      '--root',
      repoRoot,
      file.path,
      '${file.path}.pdf',
    ]);
    expect(
      result.exitCode,
      0,
      reason:
          'writer output does not compile ($label):\n'
          '${result.stderr}\n--- source ---\n${file.readAsStringSync()}',
    );
  }

  test('task assignee writer preserves text and compiles', () {
    const source = '#tylog.task(\n  id: "t1",\n  text: "Angela is here",\n)';
    final result = addTaskAssignee(source, 't1', 'angela');
    expect(
      result,
      '#tylog.task(\n  id: "t1",\n  text: "Angela is here",\n  assignees: ("angela",),\n)',
    );
    expect(addTaskAssignee(result, 't1', 'angela'), result);
    expectCompiles('task-assignee', result);
    expectCompiles('task-equipment', addTaskEquipment(result, 't1', 'TL-0201'));
  });

  test('inline issue status metadata compiles', () {
    const line =
        '- #tylog.ref-note("project")[Project] '
        '#tylog.ref-note("fixit")[fixit] description';
    const issue = IssueRef(
      notePath: 'x',
      line: 1,
      text: line,
      projectId: 'project',
      marker: 'fixit',
    );
    expectCompiles(
      'issue-status-metadata',
      setIssueStatus('$line\n', issue, 'doing'),
    );
    expectCompiles(
      'issue-github-metadata',
      setIssueGithubNumber('$line\n', issue, 123),
    );
  });

  test('removing a legacy project parent leaves a compiling header', () {
    const source =
        '#show: tylog.note.with(\n'
        '  id: "person",\n'
        '  title: "Ada",\n'
        '  kind: "person",\n'
        '  project: "lab",\n'
        '  properties: (part_of: ("lab",),),\n'
        ')\n\nBody.';
    final updated = removeNoteProperty(
      replaceNoteFields(source, const {'project': 'none'}),
      'part_of',
    );
    expect(updated, contains('project: none'));
    expect(updated, isNot(contains('part_of:')));
    expect(updated, endsWith('\n\nBody.'));
    expectCompiles('remove-legacy-project-parent', updated);
  });

  test(
    'parent additions and removals preserve metadata and body and compile',
    () {
      const body = '\n\n= Keep this heading\nText with #emph[markup].\n';
      const draft = NoteMetadataDraft(
        id: 'person',
        title: 'Person',
        kind: 'person',
        project: 'legacy',
        date: '2026-11-03',
        tags: ['tag'],
        aliases: ['Alias'],
        properties: {
          'custom': 'keep',
          'part_of': ['lab'],
        },
      );
      final original =
          '#import "/_system/tylog.typ" as tylog\n'
          '${serializeNoteHeader(draft)}$body';
      var updated = original;
      for (final parents in <List<String>>[
        ['lab', 'university', 'lab'],
        ['university'],
        [],
      ]) {
        final current = scanNote('notes/person.typ', updated);
        updated = replaceNotePartOf(
          updated,
          NoteMetadataDraft.fromNote(current),
          parents,
        );
        expect(updated.substring(updated.indexOf('\n\n= Keep')), body);
        final after = scanNote('notes/person.typ', updated);
        final expected = {
          ...draft.properties,
          'part_of': parents.toSet().toList(),
        };
        expect(after.properties, expected);
        expect(after.id, draft.id);
        expect(after.title, draft.title);
        expect(after.kind, draft.kind);
        expect(after.project, draft.project);
        expect(after.date, draft.date);
        expect(after.tags, current.tags);
        expect(after.aliases, draft.aliases);
        expect(after.partOf, [...parents.toSet(), 'legacy']);
        expectCompiles(
          'parent-edit-${parents.length}',
          updated.replaceFirst('#import "/_system/tylog.typ" as tylog\n', ''),
        );
      }
    },
  );

  test('parent edits preserve unknown header values byte for byte', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "p", title: "P", kind: "person", '
        'tags: ("z", "a"), aliases: ("Second", "First"), '
        'properties: (custom: (nested: (1, 2),), part_of: ("lab",)))\n'
        '\nBody stays exactly as written.\n';
    final updated = replaceNotePartOf(
      source,
      NoteMetadataDraft.fromNote(scanNote('notes/p.typ', source)),
      ['uni'],
    );
    expect(
      updated,
      source.replaceFirst('part_of: ("lab",)', '"part_of": ("uni",)'),
    );
    expectCompiles(
      'parent-unknown-values',
      updated.replaceFirst('#import "/_system/tylog.typ" as tylog\n', ''),
    );
  });

  test(
    'serializeNoteHeader part_of arrays compile with the existing helper',
    () {
      for (final parents in <List<String>>[
        [],
        ['lab'],
        ['lab', 'university'],
      ]) {
        final header = serializeNoteHeader(
          NoteMetadataDraft(
            id: 'person',
            title: 'Person',
            kind: 'person',
            properties: {'part_of': parents},
          ),
        );
        final array = parents.isEmpty
            ? '()'
            : '(${parents.map((parent) => '"$parent"').join(', ')},)';
        expect(header, contains('"part_of": $array'));
        expectCompiles('part-of-${parents.length}', header);
        final scanned = scanNote('notes/person.typ', header);
        expect(scanned.properties['part_of'], parents);
        final rewritten = serializeNoteHeader(
          NoteMetadataDraft.fromNote(scanned),
        );
        expect(rewritten, contains('"part_of": $array'));
        expectCompiles('part-of-rewritten-${parents.length}', rewritten);
      }
    },
  );

  // Both header forms, because they take different branches: a single-line
  // header has no trailing comma, so the field append has to supply one.
  const headers = {
    'single-line header':
        '#show: tylog.note.with(id: "a", title: "A", kind: "note")\n',
    'multi-line header':
        '#show: tylog.note.with(\n  id: "a",\n  title: "A",\n  kind: "note",\n)\n',
  };

  headers.forEach((label, source) {
    test('replaceNoteProperty output compiles ($label)', () {
      expectCompiles(
        '$label-prop',
        replaceNoteProperty(source, 'status', 'read'),
      );
    });
  });

  const tasks = {
    'single-line task':
        '#tylog.task(id: "t1", text: "Ship it", due: none, project: none)\n',
    'multi-line task':
        '#tylog.task(\n  id: "t1",\n  text: "Ship it",\n  status: "todo",\n)\n',
  };

  tasks.forEach((label, source) {
    test('replaceTaskStatus output compiles ($label)', () {
      expectCompiles('$label-status', replaceTaskStatus(source, 't1', 'done'));
    });

    test('board status transition output compiles ($label)', () {
      final updated = applyTaskStatus(source, 't1', 'done', DateTime.utc(2026));
      expect(updated, contains('status: "done"'));
      expectCompiles('$label-board-status', updated);
    });

    test('startTaskClock output compiles ($label)', () {
      expectCompiles(
        '$label-clock',
        startTaskClock(source, 't1', '2025-12-25T12:33:43'),
      );
    });

    test('start+stop clock output compiles ($label)', () {
      final started = startTaskClock(source, 't1', '2025-12-25T12:33:43');
      expectCompiles(
        '$label-clock-stop',
        stopTaskClock(started, 't1', '2025-12-25T13:45:02'),
      );
    });
  });
  test(
    'UTC clock writers preserve Cyrillic and unmodeled fields byte-exactly and compile',
    () {
      const source = '''#tylog.task(
  id: "t1", text: "Закончить работу", recurrence: "weekly",
  completed: ("2026-10-01T09:00:00Z",),
  properties: ("clocked": (), "other": "Журнал", nested: (key: "value")),
)
''';
      const from = '2026-10-07T09:00:00.000Z';
      const to = '2026-10-07T10:20:00.000Z';
      final started = startTaskClock(source, 't1', from);
      expect(
        started,
        source.replaceFirst('"clocked": ()', '"clocked": (("$from", none),)'),
      );
      expectCompiles('Cyrillic-clock-start', started);
      final stopped = stopTaskClock(started, 't1', to);
      expect(
        stopped,
        source.replaceFirst('"clocked": ()', '"clocked": (("$from", "$to"),)'),
      );
      expectCompiles('Cyrillic-clock-stop', stopped);
    },
  );
}
