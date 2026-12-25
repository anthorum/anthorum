import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

void main() {
  const path = 'notes/a.typ';
  final notes = [
    healNote('paris-id', 'notes/Paris.typ', 'Paris'),
    healNote('trip-id', 'notes/Paris Trip.typ', 'Holiday'),
    healNote('rome-id', 'notes/Rome.typ', 'Rome', aliases: ['Roma']),
    healNote('q"id', 'notes/Quoted.typ', 'Quoted'),
  ];

  test('rewrites a case-only target with a tier-1 record', () async {
    const call = '#tylog.ref-note("paris")[the city]';
    final context = healCtx(
      notes: notes,
      files: {path: 'go $call'},
      broken: [(path, 'paris')],
    );

    final records = await run(detectCaseOnly, context);

    expect(records, hasLength(1));
    final record = records.single;
    expect(record, isA<HealRecord>());
    expect(record.detector, 'case-only');
    expect(record.tier, 1);
    expect(record.edits.single.before, call);
    expect(record.edits.single.after, '#tylog.ref-note("paris-id")[the city]');
  });

  test('matches aliases, filename stems, and ids case-insensitively', () async {
    for (final (target, id) in [
      ('roma', 'rome-id'),
      ('paris trip', 'trip-id'),
      ('ROME-ID', 'rome-id'),
    ]) {
      final records = await run(
        detectCaseOnly,
        healCtx(
          notes: notes,
          files: {path: '#tylog.ref-note("$target")[label]'},
          broken: [(path, target)],
        ),
      );
      expect(records, hasLength(1), reason: target);
      expect(
        records.single.edits.single.after,
        '#tylog.ref-note("$id")[label]',
        reason: target,
      );
    }
  });

  test('leaves a folded target unresolved when multiple notes match', () async {
    final records = await run(
      detectCaseOnly,
      healCtx(
        notes: [...notes, healNote('paris-copy', 'notes/copy.typ', 'PARIS')],
        files: {path: '#tylog.ref-note("paris")[label]'},
        broken: [(path, 'paris')],
      ),
    );
    expect(records, isEmpty);
  });

  test('skips a link that is already exact (two pages share the id)', () async {
    final records = await run(
      detectCaseOnly,
      healCtx(
        notes: [...notes, healNote('paris-id', 'notes/Paris 2.typ', 'Paris 2')],
        files: {path: '#tylog.ref-note("paris-id")[label]'},
        broken: [(path, 'paris-id')],
      ),
    );
    expect(records, isEmpty);
  });

  test('does not claim suffix-id or other target groups', () async {
    final cases = [
      ('paris-id-2', notes, path),
      ('pages/Trip.md', notes, path),
      ('2023-01-12', notes, path),
      ('Guide#Intro', notes, path),
      ('paris', notes, 'projects/thesis/a.typ'),
    ];
    for (final (target, candidates, sourcePath) in cases) {
      final records = await run(
        detectCaseOnly,
        healCtx(
          notes: candidates,
          files: {sourcePath: '#tylog.ref-note("$target")[x]'},
          broken: [(sourcePath, target)],
        ),
      );
      expect(records, isEmpty, reason: '$target at $sourcePath');
    }
  });

  test('escapes a quote in the matched note id', () async {
    final records = await run(
      detectCaseOnly,
      healCtx(
        notes: notes,
        files: {path: '#tylog.ref-note("quoted")[x]'},
        broken: [(path, 'quoted')],
      ),
    );
    expect(records, hasLength(1));
    expect(records.single.edits.single.after, r'#tylog.ref-note("q\"id")[x]');
  });
}
