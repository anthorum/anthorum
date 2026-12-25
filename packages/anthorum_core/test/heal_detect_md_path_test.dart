import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

void main() {
  final notes = [
    healNote('trip-id', 'notes/trip.typ', 'Trip Plan'),
    healNote('n-id', 'notes/notes.typ', 'Notes'),
    healNote('al-id', 'notes/other.typ', 'Other', aliases: ['Side']),
    healNote('d1', 'notes/dup-one.typ', 'Dup'),
    healNote('d2', 'notes/dup-two.typ', 'Dup'),
  ];

  test('matches a markdown path to a unique title', () async {
    const path = 'notes/source.typ';
    final List<HealRecord> records = await run(
      detectMdPath,
      healCtx(
        notes: notes,
        files: {path: '#tylog.ref-note("pages/Trip Plan.md")[plan]'},
        broken: const [(path, 'pages/Trip Plan.md')],
      ),
    );
    final record = records.single;

    expect(record.detector, 'md-path');
    expect(record.tier, 1);
    expect(
      record.edits.single.before,
      '#tylog.ref-note("pages/Trip Plan.md")[plan]',
    );
    expect(record.edits.single.after, '#tylog.ref-note("trip-id")[plan]');
    expect(record.evidence, {
      'problem': 'broken-link',
      'target': 'pages/Trip Plan.md',
      'by': 'heal/1',
    });
  });

  test(
    'strips repeated md suffixes case-insensitively from basename',
    () async {
      for (final target in ['Notes.md.md', 'x/Notes.MD']) {
        final records = await run(
          detectMdPath,
          healCtx(
            notes: notes,
            files: {'source.typ': '#tylog.ref-note("$target")[n]'},
            broken: [('source.typ', target)],
          ),
        );
        expect(
          records.single.edits.single.after,
          '#tylog.ref-note("n-id")[n]',
          reason: target,
        );
      }
    },
  );

  test('matches aliases and file stems', () async {
    final alias = await run(
      detectMdPath,
      healCtx(
        notes: notes,
        files: {'source.typ': '#tylog.ref-note("Side.md")[side]'},
        broken: const [('source.typ', 'Side.md')],
      ),
    );
    expect(alias.single.edits.single.after, '#tylog.ref-note("al-id")[side]');

    final stemNotes = [
      ...notes,
      healNote('stem-id', 'notes/Stem Name.typ', 'Different Title'),
    ];
    final stem = await run(
      detectMdPath,
      healCtx(
        notes: stemNotes,
        files: {'source.typ': '#tylog.ref-note("Stem Name.md")[stem]'},
        broken: const [('source.typ', 'Stem Name.md')],
      ),
    );
    expect(stem.single.edits.single.after, '#tylog.ref-note("stem-id")[stem]');
  });

  test('matches names exactly and never by id', () async {
    for (final target in ['trip plan.md', 'trip-id.md']) {
      final records = await run(
        detectMdPath,
        healCtx(
          notes: notes,
          files: {'source.typ': '#tylog.ref-note("$target")[label]'},
          broken: [('source.typ', target)],
        ),
      );
      expect(records, isEmpty, reason: target);
    }
  });

  test('ambiguous name produces one tier two record per candidate', () async {
    const target = 'Dup.md';
    final records = await run(
      detectMdPath,
      healCtx(
        notes: notes,
        files: {'source.typ': '#tylog.ref-note("Dup.md")[dup]'},
        broken: const [('source.typ', target)],
      ),
    );

    expect(records, hasLength(2));
    expect(records.map((record) => record.tier), everyElement(2));
    expect(records.map((record) => record.detector), everyElement('md-path'));
    expect(records.map((record) => record.edits.single.after).toSet(), {
      '#tylog.ref-note("d1")[dup]',
      '#tylog.ref-note("d2")[dup]',
    });
    expect(
      records.map((record) => record.evidence['candidates']),
      everyElement(2),
    );
  });

  test('ignores unmatched, non-md, and thesis targets', () async {
    for (final (path, target) in [
      ('source.typ', 'No Such Page.md'),
      ('source.typ', 'Trip Plan.typ'),
      ('projects/thesis/source.typ', 'Trip Plan.md'),
    ]) {
      final records = await run(
        detectMdPath,
        healCtx(
          notes: notes,
          files: {path: '#tylog.ref-note("$target")[label]'},
          broken: [(path, target)],
        ),
      );
      expect(records, isEmpty, reason: '$path: $target');
    }
  });
}
