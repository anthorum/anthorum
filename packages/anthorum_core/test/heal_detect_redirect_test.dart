import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

final notes = [
  healNote('real-id', 'notes/real.typ', 'Real'),
  healNote('b-id', 'notes/b.typ', 'B'),
  healNote('c-id', 'notes/c.typ', 'C'),
];

void main() {
  group('detectRedirect', () {
    test('redirects an id target and preserves label bytes', () async {
      final records = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("md-aaa1")[Label]'},
          broken: const [('notes/a.typ', 'md-aaa1')],
          redirects: const {'md-aaa1': 'real-id'},
        ),
      );

      expect(records, hasLength(1));
      final HealRecord record = records.single;
      expect(record.detector, 'redirect');
      expect(record.tier, 1);
      expect(record.edits, hasLength(1));
      expect(record.edits.single.after, '#tylog.ref-note("real-id")[Label]');
      _expectMetadata(record, 'md-aaa1', 'notes/a.typ');
    });

    test('redirects a renamed title', () async {
      final records = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("Old Title")[Title]'},
          broken: const [('notes/a.typ', 'Old Title')],
          redirects: const {'Old Title': 'real-id'},
        ),
      );

      expect(
        records.single.edits.single.after,
        '#tylog.ref-note("real-id")[Title]',
      );
    });

    test('follows bounded chains and rejects cycles or long chains', () async {
      final chained = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("a")[A]'},
          broken: const [('notes/a.typ', 'a')],
          redirects: const {'a': 'b-id', 'b-id': 'c-id'},
        ),
      );
      expect(chained.single.edits.single.after, '#tylog.ref-note("c-id")[A]');

      final cycle = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("a")[A]'},
          broken: const [('notes/a.typ', 'a')],
          redirects: const {'a': 'b', 'b': 'a'},
        ),
      );
      expect(cycle, isEmpty);

      final tooLong = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("h0")[A]'},
          broken: const [('notes/a.typ', 'h0')],
          redirects: const {
            'h0': 'h1',
            'h1': 'h2',
            'h2': 'h3',
            'h3': 'h4',
            'h4': 'h5',
            'h5': 'h6',
            'h6': 'real-id',
          },
        ),
      );
      expect(tooLong, isEmpty);
    });

    test('requires the final id to exist in the index', () async {
      final records = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("x")[X]'},
          broken: const [('notes/a.typ', 'x')],
          redirects: const {'x': 'ghost'},
        ),
      );

      expect(records, isEmpty);
    });

    test('does not handle deleted pages', () async {
      final records = await run(
        detectRedirect,
        healCtx(
          notes: notes,
          files: {'notes/a.typ': '#tylog.ref-note("gone")[Gone]'},
          broken: const [('notes/a.typ', 'gone')],
          redirects: const {'gone': ''},
        ),
      );

      expect(records, isEmpty);
    });

    test(
      'skips missing redirects, extra arguments, and thesis paths',
      () async {
        final records = await run(
          detectRedirect,
          healCtx(
            notes: notes,
            files: {
              'notes/a.typ': '#tylog.ref-note("unknown")[Unknown]',
              'notes/b.typ': '#tylog.ref-note("x", heading: "H")[Heading]',
              'projects/thesis/chapter.typ': '#tylog.ref-note("x")[Thesis]',
            },
            broken: const [
              ('notes/a.typ', 'unknown'),
              ('notes/b.typ', 'x'),
              ('projects/thesis/chapter.typ', 'x'),
            ],
            redirects: const {'x': 'real-id'},
          ),
        );

        expect(records, isEmpty);
      },
    );

    test(
      'makes one record per file and groups repeated identical calls',
      () async {
        const call = '#tylog.ref-note("old")[Same]';
        final records = await run(
          detectRedirect,
          healCtx(
            notes: notes,
            files: {'notes/a.typ': '$call + $call', 'notes/b.typ': call},
            broken: const [('notes/a.typ', 'old'), ('notes/b.typ', 'old')],
            redirects: const {'old': 'real-id'},
          ),
        );

        expect(records, hasLength(2));
        final byPath = {for (final record in records) record.subject: record};
        expect(byPath.keys, containsAll(['notes/a.typ', 'notes/b.typ']));
        expect(byPath['notes/a.typ']!.edits, hasLength(2));
        expect(byPath['notes/b.typ']!.edits, hasLength(1));
      },
    );
  });
}

void _expectMetadata(HealRecord record, String target, String path) {
  expect(record.subject, path);
  expect(record.at, DateTime.utc(2026, 12, 3).toIso8601String());
  expect(record.device, 'devA');
  expect(record.evidence, {
    'problem': 'broken-link',
    'target': target,
    'by': 'heal/1',
  });
  expect(record.shaBefore, hasLength(1));
}
