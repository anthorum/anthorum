import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/heal_run.dart';
import 'package:anthorum_core/src/scanner.dart';
import 'package:anthorum_core/src/values.dart';

import 'heal_test_support.dart';

String expectedPage(String title) {
  final folded = foldPageName(title);
  final id =
      'heal-${sha1.convert(utf8.encode(folded)).toString().substring(0, 12)}';
  return '#import "/_system/tylog.typ" as tylog\n\n'
      '${serializeNoteHeader(NoteMetadataDraft(id: id, title: title, kind: 'note'))}'
      '\n\n= ${escapeMarkup(title)}\n\n';
}

void main() {
  test(
    'creates one deterministic tier 2 page card for links across files',
    () async {
      final context = healCtx(
        notes: [
          healNote(
            'n1',
            'notes/Stem Only.typ',
            'Other',
            aliases: ['Known Alias'],
          ),
        ],
        files: {
          'notes/a.typ': 'See #tylog.ref-note("Maria Lopes")[Maria].',
          'notes/b.typ': 'Also #tylog.ref-note("Maria Lopes")[M. Lopes].',
        },
        broken: const [
          ('notes/a.typ', 'Maria Lopes'),
          ('notes/b.typ', 'Maria Lopes'),
        ],
      );

      final records = await detectCreatePage(context);
      expect(records, hasLength(1));
      final HealRecord record = records.single;
      expect(record.detector, 'create-page');
      expect(record.tier, 2);
      expect(record.subject, 'notes/a.typ');
      expect(record.edits, hasLength(1));
      expect(record.edits.single.path, 'notes/Maria Lopes.typ');
      expect(record.edits.single.start, 0);
      expect(record.edits.single.before, '');
      expect(record.edits.single.after, expectedPage('Maria Lopes'));
      expect(record.evidence, {
        'problem': 'broken-link',
        'target': 'Maria Lopes',
        'title': 'Maria Lopes',
        'kind': 'note',
        'refs': 2,
        'by': 'heal/1',
      });
      expect((await detectCreatePage(context)).single.id, record.id);
    },
  );

  test(
    'does not create names already answered by title, alias, or stem, or multiple notes',
    () async {
      for (final (target, notes) in <(String, List<dynamic>)>[
        ('existing', [healNote('e', 'notes/e.typ', 'Existing')]),
        (
          'known alias',
          [
            healNote('e', 'notes/e.typ', 'Other', aliases: ['Known Alias']),
          ],
        ),
        ('stem only', [healNote('e', 'notes/Stem Only.typ', 'Other')]),
        ('cafe zorn', [healNote('c', 'notes/c.typ', 'Café Zorn')]),
        (
          'Duplicate',
          [
            healNote('d1', 'notes/d1.typ', 'Duplicate'),
            healNote('d2', 'notes/d2.typ', 'Duplicate'),
          ],
        ),
      ]) {
        final context = healCtx(
          notes: notes.cast(),
          files: {'notes/a.typ': '#tylog.ref-note("$target")[$target]'},
          broken: [('notes/a.typ', target)],
        );
        expect(await detectCreatePage(context), isEmpty, reason: target);
      }
    },
  );

  test(
    'excludes non-page kinds, same-name mappings, non-plain groups, and thesis paths',
    () async {
      final targets = ['a == b', '2025-01-02', 'IADE/asset.pdf', '[[broken]]'];
      final broken = <(String, String)>[
        for (final target in targets) ('notes/a.typ', target),
        ('notes/a.typ', 'Mapped Name'),
        ('notes/a.typ', 'missing.md'),
        ('projects/thesis/chapter.typ', 'Thesis Page'),
      ];
      final context = healCtx(
        notes: [healNote('mapped', 'notes/mapped.typ', 'Mapped-Name')],
        files: {
          'notes/a.typ': [
            ...[
              ...targets,
              'Mapped Name',
              'missing.md',
            ].map((target) => '#tylog.ref-note("$target")[$target]'),
          ].join(' '),
          'projects/thesis/chapter.typ':
              '#tylog.ref-note("Thesis Page")[Thesis Page]',
        },
        broken: broken,
      );
      expect(await detectCreatePage(context), isEmpty);
    },
  );

  test(
    'chooses a numbered filename when an indexed path already exists',
    () async {
      final notes = [
        healNote('old2', 'notes/Maria - Lopes.typ', 'Unrelated'),
        healNote('old3', 'notes/Maria - Lopes (2).typ', 'Also unrelated'),
      ];
      final context = healCtx(
        notes: notes,
        files: {'notes/a.typ': '#tylog.ref-note("Maria: Lopes")[Maria]'},
        broken: const [('notes/a.typ', 'Maria: Lopes')],
      );
      final records = await detectCreatePage(context);
      expect(records.single.edits.single.path, 'notes/Maria - Lopes (3).typ');
    },
  );

  test(
    'sanitizes slash in the path, preserves title, and escapes heading markup',
    () async {
      final context = healCtx(
        notes: const [],
        files: {
          'notes/a.typ':
              '#tylog.ref-note("a/b")[a/b] '
              '#tylog.ref-note("A*B")[A*B]',
        },
        broken: const [('notes/a.typ', 'a/b'), ('notes/a.typ', 'A*B')],
      );
      final records = await detectCreatePage(context);
      final slash = records.singleWhere((r) => r.evidence['title'] == 'a/b');
      expect(slash.edits.single.path, 'notes/${safeNoteFileName('a/b')}.typ');
      expect(slash.edits.single.after, contains('title: "a/b"'));
      final hash = records.singleWhere((r) => r.evidence['title'] == 'A*B');
      expect(hash.edits.single.after, contains('= A\\*B\n\n'));
    },
  );

  test(
    'created page source compiles in a temporary vault when Typst is installed',
    () async {
      if (await Process.run('typst', [
        '--version',
      ]).then((r) => r.exitCode != 0)) {
        markTestSkipped('Typst is not installed');
        return;
      }
      final context = healCtx(
        notes: const [],
        files: {'notes/a.typ': '#tylog.ref-note("Compile Page")[Compile Page]'},
        broken: const [('notes/a.typ', 'Compile Page')],
      );
      final record = (await detectCreatePage(context)).single;
      final root = await Directory.systemTemp.createTemp(
        'anthorum_create_page_',
      );
      addTearDown(() => root.delete(recursive: true));
      await Directory('${root.path}/notes').create(recursive: true);
      await Directory('${root.path}/_system').create();
      final repo = Directory.current.parent.parent;
      await File(
        '${repo.path}/typst/tylog/lib.typ',
      ).copy('${root.path}/_system/tylog.typ');
      await File(
        '${root.path}/${record.edits.single.path}',
      ).writeAsString(record.edits.single.after);
      expect(await typstCompiles(root, record.edits.single.path), isTrue);
    },
  );
}
