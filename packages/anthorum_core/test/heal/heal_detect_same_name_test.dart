import '../support/heal_test_support.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

void main() {
  final notes = [
    healNote('a-id', 'a.typ', 'a___b'),
    healNote('fb-id', 'fb.typ', 'Foo Bar'),
    healNote('ma-id', 'ma.typ', 'Maria', aliases: ['Mari-a']),
    healNote('t1', 't1.typ', 'Twin Name'),
    healNote('t2', 't2.typ', 'Twin-Name'),
  ];

  test('normalizes punctuation, case, and compatibility characters', () {
    expect(normPageName('Foo-Bar!'), 'foo bar');
    expect(normPageName('  A__B '), 'a b');
    expect(normPageName('Ｆoo'), 'foo');
  });

  test('maps namespace targets using their literal migrated title', () {
    final context = healCtx(
      notes: notes,
      files: const {},
      broken: const [('notes/a.typ', 'a/b')],
    );
    expect(sameNameMap(context)['a/b'], 'a-id');
  });

  test('folds title punctuation and aliases', () {
    final context = healCtx(
      notes: notes,
      files: const {},
      broken: const [
        ('notes/a.typ', 'Foo-Bar'),
        ('notes/a.typ', 'mari a'),
      ],
    );
    expect(sameNameMap(context), {'Foo-Bar': 'fb-id', 'mari a': 'ma-id'});
  });

  test('leaves ambiguous names out and tries the namespace key first', () {
    final ambiguous = healCtx(
      notes: notes,
      files: const {},
      broken: const [('notes/a.typ', 'twin name')],
    );
    expect(sameNameMap(ambiguous), isNot(contains('twin name')));

    // The literal namespace key is unique even though the folded key is shared.
    final namespaceNotes = [
      healNote('namespace-id', 'ns.typ', 'a___b'),
      ...notes.where((note) => note.id != 'a-id'),
      healNote('fold-collision', 'collision.typ', 'A b'),
    ];
    final fallback = healCtx(
      notes: namespaceNotes,
      files: const {},
      broken: const [('notes/a.typ', 'a/b')],
    );
    expect(sameNameMap(fallback)['a/b'], 'namespace-id');
  });

  test('excludes code, dates, assets, and damaged targets', () {
    final context = healCtx(
      notes: notes,
      files: const {},
      broken: const [
        ('notes/a.typ', 'a == b'),
        ('notes/a.typ', '2023-01-12'),
        ('notes/a.typ', 'IADE/x.pdf'),
        ('notes/a.typ', '[[damaged]]'),
      ],
    );
    expect(plainNameKind('[[damaged]]'), 'damaged');
    expect(sameNameMap(context), isEmpty);
  });

  test('builds a tier 2 record for a labeled same-name reference', () async {
    final context = healCtx(
      notes: notes,
      files: const {
        'notes/a.typ': 'see #tylog.ref-note("Foo-Bar")[fb]',
      },
      broken: const [('notes/a.typ', 'Foo-Bar')],
    );
    final records = await detectSameName(context);
    expect(records, hasLength(1));
    final HealRecord record = records.single;
    expect(record.detector, 'same-name');
    expect(record.tier, 2);
    expect(record.edits.single.after, '#tylog.ref-note("fb-id")[fb]');
    expect(record.evidence['target'], 'Foo-Bar');
    expect(record.evidence['candidate'], 'fb-id');
  });

  test('skips thesis paths and calls with extra arguments', () async {
    final context = healCtx(
      notes: notes,
      files: const {
        'projects/thesis/chapter.typ': 'see #tylog.ref-note("Foo-Bar")[fb]',
        'notes/a.typ':
            'see #tylog.ref-note("Foo-Bar", heading: "Heading")[fb]',
      },
      broken: const [
        ('projects/thesis/chapter.typ', 'Foo-Bar'),
        ('notes/a.typ', 'Foo-Bar'),
      ],
    );
    expect(await detectSameName(context), isEmpty);
  });
}
