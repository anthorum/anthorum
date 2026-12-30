import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_record.dart';

HealRecord record(List<HealEdit> edits, {Map<String, String> shaAfter = const {}}) =>
    HealRecord.proposed(
      detector: 'fake',
      tier: 1,
      at: '2026-01-01T00:00:00Z',
      device: 'fake',
      subject: 'fake',
      edits: edits,
    ).copyWith(shaAfter: shaAfter);

HealEdit edit(int start, String before, String after, {String path = 'notes/a.typ'}) =>
    HealEdit(path: path, start: start, before: before, after: after);

void main() {
  group('applyEdits', () {
    test('applies exact offsets', () {
      expect(applyEdits('a X b X c', record([edit(2, 'X', 'YY'), edit(6, 'X', 'YY')])), 'a YY b YY c');
    });
    test('uses the occurrence count when offsets shifted', () {
      expect(applyEdits('>>> a X b X c', record([edit(2, 'X', 'YY'), edit(6, 'X', 'YY')])), '>>> a YY b YY c');
    });
    test('uses a unique occurrence when one offset is wrong', () {
      expect(applyEdits('abc X xyz', record([edit(0, 'X', 'Y')])), 'abc Y xyz');
    });
    test('rejects ambiguous offsets and already-applied text', () {
      final r = record([edit(0, 'X', 'Y')]);
      expect(applyEdits('a X X', r), isNull);
      final result = applyEdits('X', r)!;
      expect(applyEdits('gone', r), isNull);
      expect(applyEdits(result, r), isNull);
    });
    test('two edits that differ are not placed by a guess', () {
      expect(applyEdits('>>> X b X', record([edit(0, 'X', 'A'), edit(4, 'X', 'B')])), isNull);
    });
    test('deletes text', () {
      expect(applyEdits('x[A]y', record([edit(1, '[A]', '')])), 'xy');
    });
    test('creates only in an empty file', () {
      final r = record([edit(0, '', 'page')]);
      expect(applyEdits('', r), 'page');
      expect(applyEdits('occupied', r), isNull);
    });
    test('rejects empty records and mixed paths', () {
      expect(applyEdits('text', record([])), isNull);
      expect(() => applyEdits('x', record([edit(0, 'x', 'y'), edit(0, 'x', 'z', path: 'other.typ')])), throwsArgumentError);
    });
    test('protects the thesis project path', () {
      final r = record([edit(0, 'x', 'y', path: 'projects/thesis/t.typ')]);
      expect(() => applyEdits('x', r), throwsArgumentError);
      expect(() => revertEdits('y', r), throwsArgumentError);
      expect(isHealProtectedPath('projects/thesis/a/b.typ'), isTrue);
      expect(isHealProtectedPath('projects/pt/a.typ'), isFalse);
      expect(isHealProtectedPath('notes/thesis.typ'), isFalse);
    });
  });

  group('revertEdits', () {
    test('uses matching sha after edits of different lengths', () {
      const original = 'a XX b c XX';
      final r0 = record([edit(2, 'XX', 'Y'), edit(9, 'XX', 'Z')]);
      final result = applyEdits(original, r0)!;
      final r = r0.copyWith(shaAfter: {'notes/a.typ': healSha(result)});
      expect(revertEdits(result, r), original);
    });
    test('without matching sha, replaces each unique after occurrence', () {
      final r = record([edit(0, 'old', 'new')], shaAfter: {'notes/a.typ': 'wrong'});
      expect(revertEdits('new with other changes', r), 'old with other changes');
    });
    test('without matching sha, two edits that differ are each undone', () {
      final r = record([edit(0, 'x', 'one'), edit(2, 'x', 'two')], shaAfter: {'notes/a.typ': 'wrong'});
      expect(revertEdits('more one two', r), 'more x x');
    });
    test('without matching sha, rejects mismatched occurrence counts', () {
      final r = record([edit(0, 'x', 'new'), edit(1, 'y', 'new')], shaAfter: {'notes/a.typ': 'wrong'});
      expect(revertEdits('new only', r), isNull);
      expect(revertEdits('new new new', r), isNull);
    });
    test('requires matching sha when after is empty', () {
      final r = record([edit(1, 'x', '')], shaAfter: {'notes/a.typ': 'wrong'});
      expect(revertEdits('abc', r), isNull);
      final matching = r.copyWith(shaAfter: {'notes/a.typ': healSha('abc')});
      expect(revertEdits('abc', matching), 'axbc');
    });
    test('does not automatically undo a created page', () {
      expect(revertEdits('page', record([edit(0, '', 'page')])), isNull);
    });
  });

  group('healSha and healPreview', () {
    test('computes sha1 of UTF-8 text', () {
      expect(healSha('abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
    });
    test('shows context, cuts, replaces newlines with spaces, and previews creates', () {
      final line = '${'a' * 80}OLD${'b' * 80}';
      final preview = healPreview(line, record([edit(80, 'OLD', 'NEW')]));
      expect(preview.before, '…${'a' * 40}OLD${'b' * 40}…');
      expect(preview.after, '…${'a' * 40}NEW${'b' * 40}…');

      final nearStart = healPreview('OLD\nright', record([edit(0, 'OLD', 'NEW')]));
      expect(nearStart.before, 'OLD right');
      expect(nearStart.after, 'NEW right');

      final created = healPreview('', record([edit(0, '', 'x' * 81)]));
      expect(created.before, '');
      expect(created.after, '${'x' * 80}…');
    });
  });

  test('undo finds the repaired line, not the same words elsewhere', () {
    const page = 'see [old] now\nmore\n';
    final r0 = record([edit(4, '[old]', '[new]')]);
    final done = applyEditsWithLines(page, r0)!;
    final r = r0.copyWith(evidence: {'lines': done.lines});
    expect(done.text, 'see [new] now\nmore\n');
    expect(revertEdits('First.\n${done.text}', r), 'First.\n$page');
    // The repaired line was written over; the words stand in another one.
    expect(revertEdits('gone\nmore about [new]\n', r), isNull);
    // A second line of the same words was never repaired.
    expect(revertEdits('${done.text}also [new]\n', r), '${page}also [new]\n');
  });

  HealRecord made(String text, HealRecord r) =>
      r.copyWith(evidence: {'lines': applyEditsWithLines(text, r)!.lines});

  String link(String id, String label) => '#anthorum.ref-note("$id")[$label]';

  test('each of two repairs on one line can be undone alone', () {
    // The target of the other link has more words than the line itself.
    final ana = link('ana', 'Ana'), anaNew = link('2026-ana', 'Ana');
    final rui = link('all my notes on people from lab 7', 'Rui');
    final ruiNew = link('2026-rui', 'Rui');
    final page = 'Met $ana and $rui at noon\nother\n';
    final first = made(page, record([edit(4, ana, anaNew)]));
    final between = applyEdits(page, first)!;
    final second = made(
      between,
      record([edit(between.indexOf(rui), rui, ruiNew)]),
    );
    final both = applyEdits(between, second)!;
    expect(revertEdits(both, first), 'Met $ana and $ruiNew at noon\nother\n');
    expect(revertEdits(both, second), between);
    // The other repair can make its link plain text or a wiki link.
    for (final other in ['Rui', '[[2026-rui|Rui]]']) {
      expect(
        revertEdits('Met $anaNew and $other at noon\n', first),
        'Met $ana and $other at noon\n',
      );
    }
  });

  test('undo refuses when the repaired line can not be told for sure', () {
    // A dead link became its label: a word that can stand anywhere.
    final dead = link('', 'Ann');
    final r = made(
      'Call $dead about the rent\n',
      record([edit(5, dead, 'Ann')]),
    );
    expect(
      revertEdits('x\nCall Ann about the rent\n', r),
      'x\nCall $dead about the rent\n',
    );
    for (final page in [
      'Call Anna about the rent\n',
      'Call Joann about the rent\n',
      'Call Ann about the budget\n',
      'Please call Ann about the rent\n',
      'Ann\n',
      // Twice, and neither line is as it was.
      '- Call Ann about the rent\n* Call Ann about the rent\n',
    ]) {
      expect(revertEdits(page, r), isNull, reason: page);
    }
    // Nothing else on the line to know it by.
    final alone = made('- $dead\n', record([edit(2, dead, 'Ann')]));
    expect(revertEdits('* Ann\n', alone), isNull);
    // From before the lines were written down.
    final old = record([edit(5, dead, 'Ann')]);
    expect(revertEdits('Call Anna\n', old), isNull);
    expect(revertEdits('Call Ann now\n', old), 'Call $dead now\n');
    final two = record([edit(5, dead, 'Ann'), edit(50, '[x]', 'Rui')]);
    expect(revertEdits('Call Anna and Rui\n', two), isNull);
  });

  test('undo with several edits, on one line and on equal lines', () {
    const page = 'a X b X\nq X\nq X\n';
    final r0 = record([
      edit(2, 'X', 'YY'),
      edit(6, 'X', 'YY'),
      edit(10, 'X', 'YY'),
      edit(14, 'X', 'YY'),
    ]);
    final done = applyEditsWithLines(page, r0)!;
    final r = r0.copyWith(evidence: {'lines': done.lines});
    expect(done.text, 'a YY b YY\nq YY\nq YY\n');
    expect(revertEdits('q YY z\n${done.text}', r), 'q YY z\n$page');
    // Three equal lines, two repairs: which two can't be told.
    expect(revertEdits('q YY\n${done.text}', r), isNull);
  });

  test('undo of two repairs that stand side by side', () {
    final r0 = record([edit(2, 'X', 'one'), edit(3, 'Z', 'two')]);
    final done = applyEditsWithLines('a XZ b\n', r0)!;
    expect(done.text, 'a onetwo b\n');
    final r = r0.copyWith(evidence: {'lines': done.lines});
    expect(revertEdits('new\n${done.text}', r), 'new\na XZ b\n');
  });

  test('undo of equal old repairs takes all of them or none', () {
    final r = record([edit(0, 'X', 'YY'), edit(9, 'X', 'YY')]);
    expect(revertEdits('new YY and YY\n', r), 'new X and X\n');
    expect(revertEdits('new YY\n', r), isNull);
    expect(revertEdits('YY YY YY\n', r), isNull);
  });

  test('undoing a line leaves the same words in another line alone', () {
    final r = HealRecord.proposed(
      detector: 'star-bullet',
      tier: 1,
      at: '2026-01-01T00:00:00Z',
      device: 'fake',
      subject: 'notes/a.typ',
      edits: [edit(0, '* tea', '- tea'), edit(6, '* milk', '- milk')],
    );
    expect(revertEdits('- tea\n- milk\nmore\n', r), '* tea\n* milk\nmore\n');
    // The repaired line was changed since; the other one was never repaired.
    expect(revertEdits('- cake\nsee - tea\n- milk\n', r), isNull);
  });

  // "Apply all" on dead links: one repair for each, on lines of their own.
  group('undo of removed lines', () {
    const page = 'Top\n- [a]\n- [b]\n- [c]\nEnd\n';

    /// The three repairs, applied in this order, all found on [page].
    (String, List<HealRecord>) applyAll() {
      var text = page;
      final records = <HealRecord>[];
      for (final name in ['a', 'b', 'c']) {
        final r = record([
          edit(page.indexOf('- [$name]'), '- [$name]\n', ''),
        ]);
        final done = applyEditsWithLines(text, r)!;
        text = done.text;
        records.add(r.copyWith(evidence: {'lines': done.lines}));
      }
      return (text, records);
    }

    for (final order in ['012', '021', '102', '120', '201', '210']) {
      test('in the order $order', () {
        var (text, records) = applyAll();
        expect(text, 'Top\nEnd\n');
        for (final i in order.split('').map(int.parse)) {
          final back = revertEdits(text, records[i]);
          expect(back, isNotNull, reason: 'repair $i on $text');
          text = back!;
        }
        expect(text, page);
      });
    }

    test('keeps what was written elsewhere since', () {
      final (text, records) = applyAll();
      expect(
        revertEdits('New\n${text}More\n', records[0]),
        'New\nTop\n- [a]\nEnd\nMore\n',
      );
    });

    test('refuses when the lines around it are gone', () {
      final (_, records) = applyAll();
      for (final r in records) {
        expect(revertEdits('Other\nwords\n', r), isNull);
      }
    });

    test('a line at the end of the page', () {
      const short = 'Top\n- [a]';
      final r = record([edit(4, '- [a]', '')]);
      final done = applyEditsWithLines(short, r)!;
      expect(
        revertEdits(
          'New\n${done.text}',
          r.copyWith(evidence: {'lines': done.lines}),
        ),
        'New\n$short',
      );
    });

    test('after another repair changed the line below', () {
      final dead = link('', 'Rui');
      final text = 'Top\n- [a]\nMet $dead today\n';
      final first = made(text, record([edit(4, '- [a]\n', '')]));
      final between = applyEdits(text, first)!;
      final second = record([edit(between.indexOf(dead), dead, 'Rui')]);
      final both = applyEdits(between, second)!;
      expect(revertEdits(both, first), 'Top\n- [a]\nMet Rui today\n');
    });
  });
}
