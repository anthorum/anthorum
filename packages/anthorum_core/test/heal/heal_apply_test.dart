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

  test('each of two repairs on one line can be undone alone', () {
    const page = 'Met [Ana] in Porto and [Rui] at noon\nother\n';
    HealRecord made(String text, HealRecord r) =>
        r.copyWith(evidence: {'lines': applyEditsWithLines(text, r)!.lines});
    final second = made(page, record([edit(23, '[Rui]', '[Rui Sousa]')]));
    final between = applyEdits(page, second)!;
    final first = made(between, record([edit(4, '[Ana]', '[Ana Luz]')]));
    final both = applyEdits(between, first)!;
    expect(
      revertEdits(both, second),
      'Met [Ana Luz] in Porto and [Rui] at noon\nother\n',
    );
    expect(revertEdits(both, first), between);
    // The line is gone; its words stand alone in another one.
    expect(revertEdits('Call [Rui Sousa] tomorrow\n', second), isNull);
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
}
