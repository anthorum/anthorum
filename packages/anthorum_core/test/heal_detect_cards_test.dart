import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_run.dart';

import 'heal_test_support.dart';

void main() {
  test(
    'needs-import makes one informational tier 2 card per file and target',
    () async {
      final context = healCtx(
        notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
        files: {
          'notes/a.typ':
              '#tylog.ref-note("IADE/Lecture 1.pdf")[lecture] '
              '#tylog.ref-note("IADE/Lecture 1.pdf")[lecture]',
          'notes/b.typ': '#tylog.ref-note("IADE/Lecture 1.pdf")[lecture]',
          'notes/c.typ': '#tylog.ref-note("_assets/pic.png")[pic]',
          'notes/d.typ': '#tylog.ref-note("slides.PPTX")[slides]',
          'projects/thesis/t.typ': '#tylog.ref-note("IADE/a.pdf")[lecture]',
        },
        broken: const [
          ('notes/a.typ', 'IADE/Lecture 1.pdf'),
          ('notes/b.typ', 'IADE/Lecture 1.pdf'),
          ('notes/c.typ', '_assets/pic.png'),
          ('notes/d.typ', 'slides.PPTX'),
          ('projects/thesis/t.typ', 'IADE/a.pdf'),
        ],
      );
      final records = await detectNeedsImport(context);
      expect(records, hasLength(4));
      expect(records.map((r) => (r.subject, r.evidence['target'])).toSet(), {
        ('notes/a.typ', 'IADE/Lecture 1.pdf'),
        ('notes/b.typ', 'IADE/Lecture 1.pdf'),
        ('notes/c.typ', '_assets/pic.png'),
        ('notes/d.typ', 'slides.PPTX'),
      });
      expect(records.map((r) => r.evidence['calls']).toSet(), {1, 2});
      expect(records.every((r) => r.edits.isEmpty && r.tier == 2), isTrue);
      expect(
        records.every((r) => r.evidence['problem'] == 'broken-link'),
        isTrue,
      );
      expect(records.every((r) => r.evidence['by'] == 'heal/1'), isTrue);
    },
  );

  test('drop-link replaces an inline call with its exact label', () async {
    final context = healCtx(
      notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
      files: {'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end'},
      broken: const [('notes/a.typ', 'abc-2')],
    );
    final records = await detectDropLink(context);
    expect(records, hasLength(1));
    expect(records.single.detector, 'drop-link');
    expect(records.single.tier, 2);
    expect(
      records.single.edits.single.before,
      '#tylog.ref-note("abc-2")[the post]',
    );
    expect(records.single.edits.single.after, 'the post');
  });

  test(
    'drop-link removes a list-only call line, including markers and newline',
    () async {
      for (final (source, marker) in [
        ('- #tylog.ref-note("abc-2")[x]\n', '- '),
        ('   + #tylog.ref-note("abc-2")[x]\n', '   + '),
      ]) {
        final records = await detectDropLink(
          healCtx(
            notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
            files: {'notes/a.typ': source},
            broken: const [('notes/a.typ', 'abc-2')],
          ),
        );
        expect(records, hasLength(1), reason: marker);
        expect(records.single.edits.single.before, source);
        expect(records.single.edits.single.after, '');
      }
      final inline = await detectDropLink(
        healCtx(
          notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
          files: {'notes/a.typ': 'text - #tylog.ref-note("abc-2")[x]\n'},
          broken: const [('notes/a.typ', 'abc-2')],
        ),
      );
      expect(inline.single.edits.single.before, '#tylog.ref-note("abc-2")[x]');
      expect(inline.single.edits.single.after, 'x');
    },
  );

  test(
    'list and inline occurrences form separate non-overlapping records',
    () async {
      const source =
          '- #tylog.ref-note("abc-2")[x]\ninline #tylog.ref-note("abc-2")[x]';
      final records = await detectDropLink(
        healCtx(
          notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
          files: {'notes/a.typ': source},
          broken: const [('notes/a.typ', 'abc-2')],
        ),
      );
      expect(records, hasLength(2));
      var changed = source;
      for (final record in records) {
        changed = applyEdits(changed, record)!;
      }
      expect(changed, 'inline x');
    },
  );

  test('dead ids drop only when no redirect owns them', () async {
    HealContext context(Map<String, String> redirects) => healCtx(
      notes: const [],
      files: {'notes/a.typ': '#tylog.ref-note("md-3f9a")[old]'},
      broken: const [('notes/a.typ', 'md-3f9a')],
      redirects: redirects,
    );
    expect((await detectDropLink(context({}))), hasLength(1));
    expect(await detectDropLink(context({'md-3f9a': 'real-id'})), isEmpty);
    expect(await detectDropLink(context({'md-3f9a': ''})), isEmpty);
    expect(await detectDeletedTarget(context({'md-3f9a': ''})), hasLength(1));
  });

  test(
    'deleted-target handles deleted plain names and ignores live redirects',
    () async {
      final deleted = await detectDeletedTarget(
        healCtx(
          notes: const [],
          files: {'notes/a.typ': '#tylog.ref-note("Gone Page")[gone]'},
          broken: const [('notes/a.typ', 'Gone Page')],
          redirects: const {'Gone Page': ''},
        ),
      );
      expect(deleted, hasLength(1));
      expect(deleted.single.detector, 'deleted-target');
      expect(deleted.single.edits.single.after, 'gone');
      final live = await detectDeletedTarget(
        healCtx(
          notes: const [],
          files: {'notes/a.typ': '#tylog.ref-note("Gone Page")[gone]'},
          broken: const [('notes/a.typ', 'Gone Page')],
          redirects: const {'Gone Page': 'real-id'},
        ),
      );
      expect(live, isEmpty);
    },
  );

  test(
    'other groups and thesis paths are ignored by all three detectors',
    () async {
      final context = healCtx(
        notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
        files: {
          for (final path in ['notes/a.typ', 'projects/thesis/t.typ'])
            path: '#tylog.ref-note("x")[x]',
        },
        broken: const [
          ('notes/a.typ', 'Project'),
          ('notes/a.typ', 'a == b'),
          ('notes/a.typ', '2023-01-12'),
          ('projects/thesis/t.typ', 'abc-2'),
          ('projects/thesis/t.typ', 'IADE/a.pdf'),
          ('projects/thesis/t.typ', 'Gone Page'),
        ],
        redirects: const {'Gone Page': ''},
      );
      expect(await detectNeedsImport(context), isEmpty);
      expect(await detectDropLink(context), isEmpty);
      expect(await detectDeletedTarget(context), isEmpty);
    },
  );

  test(
    'text after applying the list-line record compiles when Typst is installed',
    () async {
      if (await Process.run('typst', [
        '--version',
      ]).then((r) => r.exitCode != 0)) {
        markTestSkipped('Typst is not installed');
        return;
      }
      const source =
          '#import "/_system/tylog.typ" as tylog\n'
          '- #tylog.ref-note("abc-2")[x]\n'
          '= Still valid\n';
      final record = (await detectDropLink(
        healCtx(
          notes: [healNote('abc', 'notes/abc.typ', 'ABC')],
          files: {'notes/a.typ': source},
          broken: const [('notes/a.typ', 'abc-2')],
        ),
      )).single;
      final edited = applyEdits(source, record)!;
      final root = await Directory.systemTemp.createTemp('heal_drop_link_');
      addTearDown(() => root.delete(recursive: true));
      await Directory('${root.path}/notes').create(recursive: true);
      await Directory('${root.path}/_system').create();
      final repo = Directory.current.parent.parent;
      await File(
        '${repo.path}/typst/tylog/lib.typ',
      ).copy('${root.path}/_system/tylog.typ');
      await File('${root.path}/notes/a.typ').writeAsString(edited);
      expect(await typstCompiles(root, 'notes/a.typ'), isTrue);
    },
  );
}
