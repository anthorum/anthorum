import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

final notes = [
  healNote('self-id', 'notes/self.typ', 'Self'),
  healNote('guide-id', 'notes/guide.typ', 'Guide'),
  healNote('g1', 'notes/one.typ', 'Twin'),
  healNote('g2', 'notes/two.typ', 'Twin'),
];

void main() {
  group('findHeading', () {
    test('matches line headings and normalises escaped punctuation', () {
      expect(
        findHeading('= Setup\nbody\n== Install steps \n', 'Install steps'),
        'Install steps',
      );
      expect(findHeading('= C\\# notes', 'C# notes'), 'C# notes');
      expect(findHeading('text = Setup', 'Setup'), isNull);
      expect(findHeading('=Setup', 'Setup'), isNull);
      expect(findHeading('= Other', 'Missing'), isNull);
    });
  });

  group('detectAnchor', () {
    test('repairs a self anchor and groups identical occurrences', () async {
      const source =
          '#tylog.ref-note("#Setup")[label] + #tylog.ref-note("#Setup")[label]';
      final records = await run(
        detectAnchor,
        healCtx(
          notes: notes,
          files: {'notes/self.typ': '= Setup\n$source'},
          broken: const [('notes/self.typ', '#Setup')],
        ),
      );

      expect(records, hasLength(1));
      final record = records.single;
      expect(record.detector, 'anchor');
      expect(record.tier, 1);
      expect(record.edits, hasLength(2));
      expect(
        record.edits.map((edit) => edit.after),
        everyElement('#tylog.ref-note("self-id", heading: "Setup")[label]'),
      );
      _expectRecordMetadata(record, '#Setup', 'notes/self.typ');
    });

    test('resolves a page anchor from the target page', () async {
      final records = await run(
        detectAnchor,
        healCtx(
          notes: notes,
          files: {
            'notes/a.typ': '#tylog.ref-note("Guide#Install steps")[label]',
            'notes/guide.typ': '== Install steps\ntext',
          },
          broken: const [('notes/a.typ', 'Guide#Install steps')],
        ),
      );

      expect(records, hasLength(1));
      expect(
        records.single.edits.single.after,
        '#tylog.ref-note("guide-id", heading: "Install steps")[label]',
      );
      _expectRecordMetadata(
        records.single,
        'Guide#Install steps',
        'notes/a.typ',
      );
    });

    test('writes normalised and Typst-escaped headings', () async {
      final records = await run(
        detectAnchor,
        healCtx(
          notes: notes,
          files: {
            'notes/self.typ':
                '= C\\# notes\n= He said "hi"\n#tylog.ref-note("#C# notes")[one]\n#tylog.ref-note("#He said \\"hi\\"")[two]',
          },
          broken: const [
            ('notes/self.typ', '#C# notes'),
            ('notes/self.typ', '#He said "hi"'),
          ],
        ),
      );

      expect(
        records.map((record) => record.edits.single.after),
        containsAll([
          '#tylog.ref-note("self-id", heading: "C# notes")[one]',
          '#tylog.ref-note("self-id", heading: "He said \\"hi\\"")[two]',
        ]),
      );
    });

    test(
      'skips missing headings, ambiguous or absent pages, unindexed sources, and thesis paths',
      () async {
        final records = await run(
          detectAnchor,
          healCtx(
            notes: notes,
            files: {
              'notes/self.typ': '= Setup\n',
              'notes/a.typ': '#tylog.ref-note("#Missing")[x]',
              'notes/b.typ': '#tylog.ref-note("Twin#X")[x]',
              'notes/c.typ': '#tylog.ref-note("Unknown#X")[x]',
              'projects/thesis/chapter.typ': '#tylog.ref-note("#Setup")[x]',
            },
            broken: const [
              ('notes/a.typ', '#Missing'),
              ('notes/b.typ', 'Twin#X'),
              ('notes/c.typ', 'Unknown#X'),
              ('notes/unindexed.typ', '#Setup'),
              ('projects/thesis/chapter.typ', '#Setup'),
            ],
          ),
        );

        expect(records, isEmpty);
      },
    );

    test('finds a page by alias and by file stem', () async {
      final aliasNotes = [
        healNote(
          'guide-id',
          'notes/guide.typ',
          'Guide',
          aliases: const ['Manual'],
        ),
        healNote('stem-id', 'notes/appendix.typ', 'Appendix'),
        ...notes.where((note) => note.id == 'self-id'),
      ];
      final records = await run(
        detectAnchor,
        healCtx(
          notes: aliasNotes,
          files: {
            'notes/a.typ':
                '#tylog.ref-note("Manual#A")[alias]\n#tylog.ref-note("appendix#B")[stem]',
            'notes/guide.typ': '= A\n',
            'notes/appendix.typ': '= B\n',
          },
          broken: const [
            ('notes/a.typ', 'Manual#A'),
            ('notes/a.typ', 'appendix#B'),
          ],
        ),
      );

      expect(
        records.map((record) => record.edits.single.after),
        containsAll([
          '#tylog.ref-note("guide-id", heading: "A")[alias]',
          '#tylog.ref-note("stem-id", heading: "B")[stem]',
        ]),
      );
    });
  });
}

void _expectRecordMetadata(HealRecord record, String target, String path) {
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
