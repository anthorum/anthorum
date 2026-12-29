import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_actions.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_format.dart' show HealLooks, formatPagesChecked;
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/models.dart';

import '../support/heal_test_support.dart';

const _path = 'daily/2026-12-01.typ';
final _now = DateTime.utc(2026, 12, 25);

Future<List<HealRecord>> _detect(
  String source, {
  List<NoteRef> others = const [],
  String path = _path,
  Iterable<HealRecord> log = const [],
}) {
  final context = healCtx(
    notes: [
      healNote('day', path, 'Day', kind: 'daily'),
      ...others,
    ],
    files: {path: source, for (final n in others) n.path: ''},
  );
  return detectHeal(
    context.index,
    context.read,
    HealLedger(log, now: _now),
    now: _now,
    only: formatDetectorTier.keys.toSet(),
  );
}

void main() {
  final cases = <String, (String, String)>{
    'markdown-heading': ('## Plan', '== Plan'),
    'star-bullet': ('* milk', '- milk'),
    'markdown-inline': ('a **bold** word', 'a *bold* word'),
    'glued-link': (
      'https://a.org#tylog.ref-note("x")[X]',
      'https://a.org #tylog.ref-note("x")[X]',
    ),
    'escaped-bullet': (r'\- milk', '- milk'),
    'markdown-task': (
      '- [ ] call',
      '- #tylog.task(id: "2026-12-01-l2", text: "call", status: "todo")',
    ),
    'markdown-table': (
      '| a | b |\n| c | d |',
      '#table(\n  columns: 2,\n  [a], [b],\n  [c], [d],\n)',
    ),
  };
  for (final MapEntry(key: name, value: (before, after)) in cases.entries) {
    test('$name is a repair with its tier', () async {
      final record = (await _detect('Day\n$before\nend\n')).single;
      expect(record.detector, name);
      expect(record.tier, formatDetectorTier[name]);
      expect(
        applyEdits(
          'Day\n$before\nend\n',
          record,
        )!.replaceAll('anthorum.task', 'tylog.task'),
        'Day\n$after\nend\n',
      );
    });
  }

  test("'plus-bullet' asks, on imported pages only", () async {
    expect(await _detect('+ one\n+ two\n'), isEmpty);
    final record = (await _detect(
      '#let p = ("import_format": "logseq")\n+ one\n+ two\n',
    )).single;
    expect((record.detector, record.tier), ('plus-bullet', 2));
  });

  test("'wiki-link' and 'dangling-link' ask before linking a guess", () async {
    final lisbon = healNote('p-lisbon', 'notes/Lisbon.typ', 'Lisbon');
    const source =
        '## Trip\nSee [[Lisbon]] now\n#tylog.ref-note("lisbon")[there]\n';
    final records = await _detect(source, others: [lisbon]);
    expect(
      {for (final r in records) r.detector: r.tier},
      {'markdown-heading': 1, 'wiki-link': 2, 'dangling-link': 2},
    );
    expect(
      records.firstWhere((r) => r.detector == 'wiki-link').edits.single.after,
      contains('ref-note("p-lisbon")[Lisbon]'),
    );
    // Without the page there is nothing to link to.
    expect((await _detect(source)).map((r) => r.detector), [
      'markdown-heading',
    ]);
  });

  test('only daily pages are checked', () async {
    expect(await _detect('## Plan\n', path: 'notes/markdown.typ'), isEmpty);
  });

  test('a fix is logged, then undone after the page changed', () async {
    var page = '## Plan\nx\n**a** b\n';
    final log = <HealRecord>[];
    Future<HealOutcome> act(HealRecord r, {bool undo = false}) => undo
        ? undoHealRecord(
            r,
            read: (_) async => page,
            write: (_, change) async {
              page = change(page);
              return true;
            },
            append: (rows) async => log.addAll(rows),
            device: 'd',
            now: _now.add(const Duration(minutes: 1)),
          )
        : applyHealRecord(
            r,
            read: (_) async => page,
            write: (_, change) async {
              page = change(page);
              return true;
            },
            append: (rows) async => log.addAll(rows),
            status: 'applied',
            device: 'd',
            now: _now,
          );
    for (final record in (await _detect(page)).reversed) {
      expect(await act(record), HealOutcome.done);
    }
    expect(page, '== Plan\nx\n*a* b\n');
    expect(log.map((r) => r.status), ['applied', 'applied']);

    page = 'New first line\n$page';
    final heading = log.firstWhere((r) => r.detector == 'markdown-heading');
    expect(await act(heading, undo: true), HealOutcome.done);
    expect(page, 'New first line\n## Plan\nx\n*a* b\n');
    // What the owner undid stays undone.
    expect(await _detect(page, log: log), isEmpty);
  });

  test(
    'one card covers a page, and can be undone after another edit',
    () async {
      const source = '- [ ] one\nx\n- [x] two\n';
      final card = (await _detect(source)).single;
      expect(card.edits, hasLength(2));
      final done = applyEdits(source, card)!;
      expect(revertEdits('Top\n$done', card), 'Top\n$source');
      expect(revertEdits(done.replaceFirst('one', 'uno'), card), isNull);
      // Declined, and the page grew above it: the card stays away.
      final again = await _detect(
        'Top\n$source',
        log: [card.copyWith(status: 'rejected', at: _now.toIso8601String())],
      );
      expect(again, isEmpty);
    },
  );

  test('a link repair on the same line goes first', () async {
    const source = '## Go **now** #tylog.ref-note("")[Home]\n';
    final context = healCtx(
      notes: [healNote('day', _path, 'Day')],
      files: {_path: source},
      broken: [(_path, '')],
    );
    final records = await detectHeal(
      context.index,
      context.read,
      HealLedger(const []),
      now: _now,
    );
    expect(records.map((r) => r.detector), ['empty-target']);
  });

  test('3,000 daily pages are checked in a few seconds', () async {
    final notes = [
      for (var i = 0; i < 3000; i++) healNote('d$i', 'daily/d$i.typ', 'D$i'),
    ];
    final body = List.filled(
      40,
      '- a line of text with #tylog.ref-note("d1")[a link] and *bold* words',
    ).join('\n');
    final context = healCtx(
      notes: notes,
      files: {for (final n in notes) n.path: '$body\n'},
    );
    final watch = Stopwatch()..start();
    await detectHeal(context.index, context.read, HealLedger(const []));
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    // The second time no page is checked again.
    final checked = formatPagesChecked;
    final again = healCtx(
      notes: notes,
      files: {for (final n in notes) n.path: '$body\n'},
    );
    await detectHeal(again.index, again.read, HealLedger(const []));
    expect(formatPagesChecked, checked);
  });

  test('a page is read again only after it changed', () async {
    final files = {
      'daily/a.typ': 'Quiet.\n',
      'daily/b.typ': 'See #tylog.ref-note("Boat")[Boat].\n',
      'notes/imported.typ': 'Words.\n',
    };
    final marks = {for (final path in files.keys) path: '1:1'};
    final boats = <NoteRef>[];
    final looks = HealLooks();
    Future<(Set<String> read, Set<String> found)> run() async {
      final read = <String>{};
      final notes = [
        for (final path in files.keys)
          NoteRef(
            id: path,
            path: path,
            title: path,
            outgoingLinks: const [],
            properties: {if (path.startsWith('notes/')) 'import_format': 'md'},
            fingerprint: marks[path],
          ),
        ...boats,
      ];
      final records = await detectHeal(
        VaultIndex(
          notesByPath: {for (final note in notes) note.path: note},
          backlinksByTarget: const {},
        ),
        (path) async {
          read.add(path);
          return files[path]!;
        },
        HealLedger(const []),
        now: _now,
        looks: looks,
      );
      return (read, {for (final r in records) '${r.detector} ${r.subject}'});
    }

    var (read, found) = await run();
    expect(read, files.keys.toSet());
    expect(found, isEmpty);

    (read, found) = await run();
    expect(read, isEmpty);

    // Changed: that page alone.
    files['daily/a.typ'] = '## Plan\n';
    marks['daily/a.typ'] = '2:1';
    (read, found) = await run();
    expect(read, {'daily/a.typ'});
    expect(found, {'markdown-heading daily/a.typ'});

    // A page came that an old link may mean: the page with the link again.
    boats.add(healNote('boat-id', 'notes/boat.typ', 'boat'));
    (read, found) = await run();
    expect(read, contains('daily/b.typ'));
    expect(found, contains('dangling-link daily/b.typ'));
  });
}
